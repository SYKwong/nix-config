#!/usr/bin/env python3
"""Parse per-host `dix diff` output and update a GitLab MR description with package changes."""

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path

SECTION_START_MARKER = "<!-- flake-package-diff:start -->"
SECTION_END_MARKER = "<!-- flake-package-diff:end -->"
MAX_SUMMARY_PACKAGES = 60
MAX_DESCRIPTION_CHARS = 200_000
MAX_RAW_DIFF_CHARS_PER_HOST = 25_000

ANSI_ESCAPE_RE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\r")
HOST_HEADER_RE = re.compile(r"^=== Package diff:\s*(.+?)\s*===$")
SKIPPED_HOSTS_RE = re.compile(r"^=== Skipped unchanged hosts:\s*(.+?)\s*===$")
SECTION_HEADER_RE = re.compile(r"^(CHANGED|ADDED|REMOVED)\s+\((\d+)\)$")
PACKAGE_LINE_RE = re.compile(r"^\[([UDCAR])([*+.\-])\]\s+(\S+)\s+(.*)$")
SIZE_LINE_RE = re.compile(r"^SIZE:\s+.+?\(([^)]+)\)\s*$")
TRAILING_SIZE_RE = re.compile(r",\s*[+-]\d+(?:\.\d+)?\s*(?:B|KiB|MiB|GiB|TiB)\s*$")
MULTIPLICITY_RE = re.compile(r"\s+×\d+$")
NIX_OUTPUT_SUFFIX_RE = re.compile(
    r"(?:[-_](?:bin|dev|doc|lib|libgcc|man|info|data|out|host|getent|python|terminfo|fish-completions))+$"
)


@dataclass
class PackageChange:
    kind: str
    is_direct: bool
    name: str
    version_display: str


@dataclass
class HostDiff:
    host: str
    raw_lines: list[str] = field(default_factory=list)
    changed_count: int = 0
    added_count: int = 0
    removed_count: int = 0
    size_delta: str = "—"
    unavailable_reason: str = ""
    packages: list[PackageChange] = field(default_factory=list)


def strip_ansi(text: str) -> str:
    return ANSI_ESCAPE_RE.sub("", text)


def escape_table_cell(text: str) -> str:
    return text.replace("|", "\\|").replace("\n", " ").strip()


def simplify_version_side(side: str) -> list[str]:
    versions: list[str] = []
    seen: set[str] = set()
    for raw_token in side.split(","):
        token = MULTIPLICITY_RE.sub("", raw_token.strip()).strip()
        if not token or token in ("<unchanged>", "<none>"):
            continue
        cleaned = NIX_OUTPUT_SUFFIX_RE.sub("", token)
        if not cleaned:
            cleaned = token
        if cleaned not in seen:
            seen.add(cleaned)
            versions.append(cleaned)
    return versions


def parse_version_display(kind: str, raw_details: str) -> str:
    without_size = TRAILING_SIZE_RE.sub("", raw_details.strip()).strip()
    if kind in ("U", "D", "C"):
        if " -> " not in without_size:
            return ""
        old_side, new_side = without_size.split(" -> ", 1)
        old_versions = simplify_version_side(old_side)
        new_versions = simplify_version_side(new_side)
        if not old_versions and not new_versions:
            return ""
        if (not old_versions and "<unchanged>" in old_side) or (not new_versions and "<unchanged>" in new_side):
            return ""
        if old_versions == new_versions:
            return ""
        old_text = ", ".join(old_versions) if old_versions else "<none>"
        new_text = ", ".join(new_versions) if new_versions else "<none>"
        return f"`{old_text}` → `{new_text}`"

    versions = simplify_version_side(without_size)
    if not versions:
        return ""
    return f"`{', '.join(versions)}`"


def parse_dix_diff(raw_text: str) -> tuple[list[HostDiff], list[str]]:
    clean_text = strip_ansi(raw_text)
    hosts: list[HostDiff] = []
    skipped_hosts: list[str] = []
    current_host: HostDiff | None = None

    for line in clean_text.splitlines():
        skipped_match = SKIPPED_HOSTS_RE.match(line.strip())
        if skipped_match:
            skipped_hosts.extend(skipped_match.group(1).split())
            continue

        host_match = HOST_HEADER_RE.match(line.strip())
        if host_match:
            current_host = HostDiff(host=host_match.group(1).strip())
            hosts.append(current_host)
            continue

        if current_host is None:
            continue

        current_host.raw_lines.append(line)
        stripped = line.strip()
        if not stripped:
            continue

        if stripped.startswith("(") and stripped.endswith(")") and "skipped" in stripped.lower():
            current_host.unavailable_reason = stripped.strip("()")
            continue

        section_match = SECTION_HEADER_RE.match(stripped)
        if section_match:
            section_name = section_match.group(1)
            count = int(section_match.group(2))
            if section_name == "CHANGED":
                current_host.changed_count = count
            elif section_name == "ADDED":
                current_host.added_count = count
            elif section_name == "REMOVED":
                current_host.removed_count = count
            continue

        size_match = SIZE_LINE_RE.match(stripped)
        if size_match:
            current_host.size_delta = size_match.group(1).strip()
            continue

        pkg_match = PACKAGE_LINE_RE.match(stripped)
        if pkg_match:
            kind = pkg_match.group(1)
            directness = pkg_match.group(2)
            pkg_name = pkg_match.group(3)
            raw_details = pkg_match.group(4)
            version_display = parse_version_display(kind, raw_details)
            if version_display:
                current_host.packages.append(
                    PackageChange(
                        kind=kind,
                        is_direct=directness in ("*", "+", "-"),
                        name=pkg_name,
                        version_display=version_display,
                    )
                )

    return hosts, skipped_hosts


def format_host_list(host_names: list[str], total_diffed_hosts: int) -> str:
    unique_hosts = sorted(set(host_names))
    if total_diffed_hosts > 1 and len(unique_hosts) == total_diffed_hosts:
        return f"all {total_diffed_hosts} changed hosts"
    if len(unique_hosts) <= 3:
        return ", ".join(f"`{name}`" for name in unique_hosts)
    return f"{len(unique_hosts)} hosts"


def truncate_block(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    omitted = len(text) - limit
    return f"{text[:limit].rstrip()}\n\n[... truncated {omitted:,} characters; see verify-flake job log for full output ...]"


def render_package_diff_markdown(hosts: list[HostDiff], skipped_hosts: list[str]) -> str:
    lines: list[str] = [SECTION_START_MARKER, "## Package Changes", ""]

    if not hosts:
        lines.append("No fleet host package changes detected.")
        if skipped_hosts:
            skipped_list = ", ".join(f"`{host}`" for host in sorted(set(skipped_hosts)))
            lines.append("")
            lines.append(f"Unchanged hosts: {skipped_list}")
        lines.append(SECTION_END_MARKER)
        return "\n".join(lines)

    lines.extend(
        [
            "### Fleet Summary",
            "",
            "| Host | Changed | Added | Removed | Size Delta |",
            "| --- | ---: | ---: | ---: | ---: |",
        ]
    )
    diffed_host_count = 0
    for host_diff in hosts:
        if host_diff.unavailable_reason:
            reason = escape_table_cell(host_diff.unavailable_reason)
            lines.append(f"| `{escape_table_cell(host_diff.host)}` | — | — | — | {reason} |")
            continue
        diffed_host_count += 1
        lines.append(
            f"| `{escape_table_cell(host_diff.host)}` | {host_diff.changed_count} | "
            f"{host_diff.added_count} | {host_diff.removed_count} | `{escape_table_cell(host_diff.size_delta)}` |"
        )

    if skipped_hosts:
        skipped_list = ", ".join(f"`{host}`" for host in sorted(set(skipped_hosts)))
        lines.append("")
        lines.append(f"Unchanged hosts skipped: {skipped_list}")

    aggregated: dict[tuple[str, str, str], tuple[bool, list[str]]] = {}
    for host_diff in hosts:
        for pkg in host_diff.packages:
            key = (pkg.kind, pkg.name, pkg.version_display)
            if key in aggregated:
                is_direct, host_list = aggregated[key]
                aggregated[key] = (is_direct or pkg.is_direct, [*host_list, host_diff.host])
            else:
                aggregated[key] = (pkg.is_direct, [host_diff.host])

    kind_labels = {
        "U": "Upgraded",
        "D": "Downgraded",
        "C": "Changed",
        "A": "Added",
        "R": "Removed",
    }
    kind_order = {"U": 0, "A": 1, "R": 2, "D": 3, "C": 4}

    sorted_entries = sorted(
        aggregated.items(),
        key=lambda item: (
            0 if item[1][0] else 1,
            kind_order.get(item[0][0], 9),
            item[0][1].lower(),
            item[0][2],
        ),
    )

    if sorted_entries:
        lines.extend(
            [
                "",
                "### Updated Packages",
                "",
                "| Change | Package | Version | Hosts |",
                "| --- | --- | --- | --- |",
            ]
        )
        displayed_entries = sorted_entries[:MAX_SUMMARY_PACKAGES]
        for (kind, pkg_name, version_display), (_, host_list) in displayed_entries:
            change_label = kind_labels.get(kind, kind)
            hosts_cell = format_host_list(host_list, diffed_host_count)
            lines.append(
                f"| {change_label} | `{escape_table_cell(pkg_name)}` | "
                f"{escape_table_cell(version_display)} | {escape_table_cell(hosts_cell)} |"
            )

        if len(sorted_entries) > MAX_SUMMARY_PACKAGES:
            omitted_count = len(sorted_entries) - MAX_SUMMARY_PACKAGES
            lines.append("")
            lines.append(
                f"*Showing {MAX_SUMMARY_PACKAGES} of {len(sorted_entries)} package version changes "
                f"({omitted_count} more in per-host diffs below).*"
            )
    elif diffed_host_count > 0:
        lines.extend(
            [
                "",
                "No top-level package version bumps detected (closure-only rebuilds; expand per-host diffs below).",
            ]
        )

    lines.extend(["", "### Per-Host `dix diff`", ""])
    for host_diff in hosts:
        raw_body = "\n".join(host_diff.raw_lines).strip()
        if not raw_body:
            continue
        if host_diff.unavailable_reason:
            summary_stats = host_diff.unavailable_reason
        else:
            summary_stats = (
                f"{host_diff.changed_count} changed, {host_diff.added_count} added, "
                f"{host_diff.removed_count} removed, {host_diff.size_delta}"
            )
        truncated_body = truncate_block(raw_body, MAX_RAW_DIFF_CHARS_PER_HOST)
        lines.extend(
            [
                "<details>",
                f"<summary><code>{escape_table_cell(host_diff.host)}</code> ({escape_table_cell(summary_stats)})</summary>",
                "",
                "```text",
                truncated_body,
                "```",
                "",
                "</details>",
                "",
            ]
        )

    lines.append(SECTION_END_MARKER)
    return "\n".join(lines).strip()


def merge_description(existing_description: str, diff_section: str) -> str:
    pattern = re.compile(
        rf"{re.escape(SECTION_START_MARKER)}.*?{re.escape(SECTION_END_MARKER)}",
        flags=re.DOTALL,
    )
    if pattern.search(existing_description):
        merged = pattern.sub(lambda _: diff_section, existing_description)
    elif existing_description.strip():
        merged = f"{existing_description.rstrip()}\n\n{diff_section}"
    else:
        merged = diff_section

    if len(merged) > MAX_DESCRIPTION_CHARS:
        return truncate_block(merged, MAX_DESCRIPTION_CHARS)
    return merged


def gitlab_api_request(url: str, token: str, method: str = "GET", payload: dict | None = None) -> object:
    headers = {"PRIVATE-TOKEN": token}
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode("utf-8")

    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read().decode("utf-8"))


def update_mr_description(diff_section: str) -> None:
    token = os.environ.get("GITLAB_AI_TOKEN", "").strip()
    api_base = os.environ.get("CI_API_V4_URL", "").strip()
    project_id = os.environ.get("CI_PROJECT_ID", "").strip()
    mr_iid = os.environ.get("CI_MERGE_REQUEST_IID", "").strip()

    if not token:
        print("==> [INFO] GITLAB_AI_TOKEN is not set; skipping MR description update.")
        return

    if not (api_base and project_id and mr_iid):
        print("==> [INFO] Not running inside a GitLab MR pipeline; skipping MR description update.")
        return

    mr_url = f"{api_base}/projects/{project_id}/merge_requests/{mr_iid}"
    mr_data = gitlab_api_request(mr_url, token, method="GET")
    existing_description = ""
    if isinstance(mr_data, dict):
        existing_description = str(mr_data.get("description") or "")

    updated_description = merge_description(existing_description, diff_section)
    if updated_description == existing_description:
        print("==> [INFO] MR description already up to date.")
        return

    gitlab_api_request(mr_url, token, method="PUT", payload={"description": updated_description})
    print(f"==> [OK] Updated MR !{mr_iid} description with package diff summary.")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Update a GitLab flake-update MR description with deterministic `dix diff` package changes."
    )
    parser.add_argument(
        "--dix-diff",
        type=Path,
        default=Path("dix-diff.txt"),
        help="Path to combined per-host `dix diff` output file.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Print the generated Markdown section without calling the GitLab API.",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    if not args.dix_diff.is_file():
        print(f"==> [INFO] {args.dix_diff} not found; skipping MR description update.")
        return 0

    raw_text = args.dix_diff.read_text(encoding="utf-8", errors="replace")
    if not raw_text.strip():
        print(f"==> [INFO] {args.dix_diff} is empty; skipping MR description update.")
        return 0

    hosts, skipped_hosts = parse_dix_diff(raw_text)
    diff_section = render_package_diff_markdown(hosts, skipped_hosts)

    if args.dry_run:
        print(diff_section)
        return 0

    try:
        update_mr_description(diff_section)
    except urllib.error.HTTPError as error:
        details = error.read().decode("utf-8", errors="replace").strip()
        print(f"==> [WARN] Failed to update GitLab MR description: {error} ({details})", file=sys.stderr)
        return 1
    except urllib.error.URLError as error:
        print(f"==> [WARN] Failed to update GitLab MR description: {error}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
