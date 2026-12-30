#!/usr/bin/env python3
"""Deterministic repository policy checks for GitLab CI merge requests."""

import argparse
import os
import re
import subprocess
import sys
from dataclasses import dataclass

CONVENTIONAL_TITLE_RE = re.compile(
    r"^(feat|fix|docs|chore|refactor|perf|test|ci|build|style|revert)(\([a-z0-9_.,/-]+\))?!?: \S.+"
)
DRAFT_PREFIX_RE = re.compile(r"^(?:Draft:|WIP:|\[Draft\])\s*", re.IGNORECASE)
ALLOWED_LOCKFILE_BRANCH_RE = re.compile(r"^(flake-update-|wallpaper-update-)")
ALLOW_LOCKFILE_LABEL = "allow-lockfile-update"
LUA_ANON_TABLE_FN_RE = re.compile(r"^\+\s*[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z0-9_.]*\s*=\s*function\s*\(")
HARDCODED_ID_RE = re.compile(r"^\+(?!\s*#).*\b(uid|gid)\s*=\s*[0-9]+\s*;")
DOC_SYNC_PREFIXES = ("hosts/", "modules/", "home/", ".gitlab/")
DOC_SYNC_FILES = (".gitlab-ci.yml", "flake.nix", "outputs.nix", "justfile")


@dataclass
class PolicyReport:
    errors: list[str]
    warnings: list[str]


def run_git(arguments: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *arguments],
        capture_output=True,
        text=True,
        check=False,
    )


def resolve_base_ref(explicit_base_ref: str | None) -> str:
    if explicit_base_ref:
        return explicit_base_ref

    ci_base_sha = os.environ.get("CI_MERGE_REQUEST_DIFF_BASE_SHA", "").strip()
    if ci_base_sha:
        completed = run_git(["fetch", "--depth=1", "origin", ci_base_sha])
        if completed.returncode != 0:
            print(
                f"==> [WARN] Failed to fetch base SHA {ci_base_sha}: {completed.stderr.strip()}",
                file=sys.stderr,
            )
        return ci_base_sha

    return "HEAD~1"


def check_conventional_title(mr_title: str, errors: list[str]) -> None:
    if not mr_title:
        return
    normalized = DRAFT_PREFIX_RE.sub("", mr_title).strip()
    if not CONVENTIONAL_TITLE_RE.match(normalized):
        errors.append(
            f"MR title `{mr_title}` does not follow Conventional Commits "
            "(`<type>(<scope>): <description>`, e.g. `feat(ci): ...`)."
        )


def check_hardware_config_edits(base_ref: str, errors: list[str]) -> None:
    modified = run_git(["diff", "--diff-filter=M", "--name-only", f"{base_ref}...HEAD"])
    for path in modified.stdout.splitlines():
        if path == "hardware-configuration.nix" or path.endswith("/hardware-configuration.nix"):
            errors.append(
                f"Auto-generated `{path}` was modified (never edit `hardware-configuration.nix` manually)."
            )


def check_flake_lock_policy(
    changed_files: list[str],
    branch_name: str,
    mr_labels: set[str],
    errors: list[str],
) -> None:
    if "flake.lock" not in changed_files:
        return
    if (
        "flake.nix" in changed_files
        or ALLOWED_LOCKFILE_BRANCH_RE.match(branch_name)
        or ALLOW_LOCKFILE_LABEL in mr_labels
    ):
        return
    errors.append(
        "`flake.lock` was modified without changing `flake.nix` "
        "(lockfile updates are managed by `update-flake-mr` / `update-wallpaper`; "
        f"add the `{ALLOW_LOCKFILE_LABEL}` MR label or use a `flake-update-*` branch for emergency manual bumps)."
    )


def check_added_lines_conventions(base_ref: str, changed_files: list[str], errors: list[str]) -> None:
    lua_files = [path for path in changed_files if path.endswith(".lua")]
    if lua_files:
        diff = run_git(["diff", "-U0", f"{base_ref}...HEAD", "--", *lua_files]).stdout
        current_file = ""
        for line in diff.splitlines():
            if line.startswith("+++ b/"):
                current_file = line[len("+++ b/") :]
            elif LUA_ANON_TABLE_FN_RE.match(line):
                errors.append(
                    f"`{current_file}` uses anonymous table function assignment (`{line[1:].strip()}`); "
                    "use `function table.name()` syntax instead."
                )

    nix_files = [
        path for path in changed_files if path.endswith(".nix") and (path.startswith("hosts/") or path.startswith("modules/"))
    ]
    if nix_files:
        diff = run_git(["diff", "-U0", f"{base_ref}...HEAD", "--", *nix_files]).stdout
        current_file = ""
        for line in diff.splitlines():
            if line.startswith("+++ b/"):
                current_file = line[len("+++ b/") :]
            elif HARDCODED_ID_RE.match(line):
                errors.append(
                    f"`{current_file}` introduces a hardcoded numeric UID/GID (`{line[1:].strip()}`); "
                    "prefer dynamic `username` and `users` group."
                )


def check_advisories(changed_files: list[str], warnings: list[str]) -> None:
    touches_config = any(
        path.startswith(DOC_SYNC_PREFIXES) or path in DOC_SYNC_FILES for path in changed_files
    )
    touches_docs = any(path.endswith(".md") for path in changed_files)
    if touches_config and not touches_docs:
        warnings.append(
            "Config/module/CI files changed without any `*.md` update — verify whether `docs/` or module `README.md` needs syncing."
        )

    if "home/ai/antigravity.nix" in changed_files:
        warnings.append(
            "`home/ai/antigravity.nix` changed — ensure the mandatory Antigravity CLI hook verification suite in `AGENTS.md` was executed."
        )


def run_checks(base_ref: str, mr_title: str, branch_name: str, mr_labels: set[str]) -> PolicyReport:
    errors: list[str] = []
    warnings: list[str] = []

    changed_output = run_git(["diff", "--name-only", f"{base_ref}...HEAD"]).stdout
    changed_files = [line.strip() for line in changed_output.splitlines() if line.strip()]

    check_conventional_title(mr_title, errors)
    check_hardware_config_edits(base_ref, errors)
    check_flake_lock_policy(changed_files, branch_name, mr_labels, errors)
    check_added_lines_conventions(base_ref, changed_files, errors)
    check_advisories(changed_files, warnings)

    return PolicyReport(errors=errors, warnings=warnings)


def format_markdown(report: PolicyReport) -> str:
    if not report.errors and not report.warnings:
        return "All deterministic policy checks passed."

    lines: list[str] = []
    for item in report.errors:
        lines.append(f"- **FAIL:** {item}")
    for item in report.warnings:
        lines.append(f"- **WARN:** {item}")
    return "\n".join(lines)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Run deterministic repository policy checks.")
    parser.add_argument("--base-ref", default=None, help="Override git base ref (for local testing).")
    parser.add_argument("--mr-title", default=None, help="Override MR title (for local testing).")
    parser.add_argument("--branch", default=None, help="Override source branch name (for local testing).")
    parser.add_argument(
        "--mr-labels",
        default=None,
        help="Comma-separated MR labels override (defaults to CI_MERGE_REQUEST_LABELS).",
    )
    parser.add_argument(
        "--format",
        choices=("text", "markdown"),
        default="text",
        help="Output format (default: text).",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    base_ref = resolve_base_ref(args.base_ref)
    mr_title = args.mr_title if args.mr_title is not None else os.environ.get("CI_MERGE_REQUEST_TITLE", "").strip()
    branch_name = (
        args.branch
        if args.branch is not None
        else os.environ.get("CI_MERGE_REQUEST_SOURCE_BRANCH_NAME", "").strip()
    )

    raw_labels = (
        args.mr_labels
        if args.mr_labels is not None
        else os.environ.get("CI_MERGE_REQUEST_LABELS", "")
    )
    mr_labels = {label.strip() for label in raw_labels.split(",") if label.strip()}

    report = run_checks(base_ref, mr_title, branch_name, mr_labels)

    if args.format == "markdown":
        print(format_markdown(report))
    else:
        for warning in report.warnings:
            print(f"==> [WARN] {warning}")
        for error in report.errors:
            print(f"==> [FAIL] {error}", file=sys.stderr)
        if not report.errors:
            print("==> [OK] All deterministic policy checks passed.")

    return 1 if report.errors else 0


if __name__ == "__main__":
    sys.exit(main())
