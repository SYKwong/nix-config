#!/usr/bin/env python3
"""Overnight monthly codebase quality audit powered by deterministic checks + local LLM."""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path

from comfyui_preempt import preempt_comfyui

DEFAULT_API_URL = "http://ai.home.arpa:8080/v1/chat/completions"
DEFAULT_MODEL = "qwen4"
DEFAULT_TIMEOUT_SECONDS = 600
DEFAULT_MAX_TOKENS = 4096
MAX_DOMAIN_CHARS = 180_000
MAX_FILE_CHARS = 24_000
MAX_AGENTS_CHARS = 16_000

BINARY_OR_SKIP_SUFFIXES = (
    ".age",
    ".png",
    ".jpg",
    ".jpeg",
    ".webp",
    ".gif",
    ".ico",
    ".svg",
    ".ttf",
    ".otf",
    ".woff",
    ".woff2",
    ".pdf",
    ".gz",
    ".tar",
    ".zst",
    ".lock",
)

MD_LINK_RE = re.compile(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
LUA_ANON_TABLE_FN_RE = re.compile(r"^\s*[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z0-9_.]*\s*=\s*function\s*\(")
HARDCODED_ID_RE = re.compile(r"^(?!\s*#).*\b(uid|gid)\s*=\s*[0-9]+\s*;")
LEGACY_SHELL_RE = re.compile(r"\b(waybar|swaybg|swaylock|swayidle)\b", re.IGNORECASE)


@dataclass(frozen=True)
class AuditDomain:
    key: str
    title: str
    focus: str


AUDIT_DOMAINS: tuple[AuditDomain, ...] = (
    AuditDomain(
        key="servers",
        title="Servers & Security",
        focus=(
            "Audit NixOS server hosts and Proxmox VM/LXC profiles for firewall exposure, "
            "systemd hardening/restart gaps, HA/reboot race conditions, secret file permissions, "
            "and reliability pitfalls."
        ),
    ),
    AuditDomain(
        key="workstations",
        title="Workstations, Home & Dotfiles",
        focus=(
            "Audit workstation hosts, reusable modules, Home Manager configs, and dotfiles for "
            "dead/unused options, NixOS deprecations, duplicated config, broken keybind/script targets, "
            "and Hyprland/Noctalia consistency."
        ),
    ),
    AuditDomain(
        key="ci",
        title="CI/CD & Automation",
        focus=(
            "Audit GitLab CI, GitHub Actions, helper scripts, and justfile recipes for error handling, "
            "token/permission scoping, shell quoting/subshell bugs, race conditions, and maintainability."
        ),
    ),
    AuditDomain(
        key="secrets-provisioning",
        title="Secrets, Overlays & Provisioning",
        focus=(
            "Audit agenix secret mappings, host SSH keys, overlays, flake inputs/outputs, installer ISO, "
            "and adopt.sh for stale host entries, potentially obsolete overlay workarounds, or provisioning drift."
        ),
    ),
    AuditDomain(
        key="docs-drift",
        title="Documentation vs. Code Drift",
        focus=(
            "Compare documentation and module READMEs against the repository inventory (hosts, justfile recipes, "
            "CI jobs) to catch stale IPs, ports, CLI flags, host placements, or renamed paths."
        ),
    ),
)


def list_tracked_files() -> list[str]:
    completed = subprocess.run(
        ["git", "ls-files"],
        capture_output=True,
        text=True,
        check=True,
    )
    return [line.strip() for line in completed.stdout.splitlines() if line.strip()]


def should_include_file(path: str) -> bool:
    if path.endswith("hardware-configuration.nix") or path == "flake.lock":
        return False
    lower = path.lower()
    return not any(lower.endswith(suffix) for suffix in BINARY_OR_SKIP_SUFFIXES)


def files_for_domain(domain_key: str, tracked_files: list[str]) -> list[str]:
    selected: list[str] = []
    for path in tracked_files:
        if not should_include_file(path):
            continue
        if domain_key == "servers":
            if path.startswith("hosts/server/") or path.startswith("modules/profiles/proxmox-"):
                selected.append(path)
        elif domain_key == "workstations":
            is_workstation_module = (
                path.startswith("modules/")
                and not path.startswith("modules/profiles/proxmox-")
                and not path.startswith("modules/shell-scripts/")
            )
            if (
                path.startswith("hosts/workstation/")
                or is_workstation_module
                or path.startswith("home/")
                or path.startswith("config/")
            ):
                selected.append(path)
        elif domain_key == "ci":
            if (
                path in (".gitlab-ci.yml", "justfile")
                or path.startswith(".gitlab/")
                or path.startswith(".github/")
                or path.startswith("modules/shell-scripts/")
            ):
                selected.append(path)
        elif domain_key == "secrets-provisioning":
            if (
                path in ("flake.nix", "outputs.nix", "adopt.sh")
                or path.startswith("secrets/")
                or path.startswith("overlays/")
                or path.startswith("hosts/installer/")
            ):
                selected.append(path)
        elif domain_key == "docs-drift":
            if path.endswith(".md"):
                selected.append(path)
    return selected


def run_static_checks(tracked_files: list[str]) -> list[str]:
    findings: list[str] = []
    tracked_set = set(tracked_files)

    # 1. Broken relative Markdown links
    for path in tracked_files:
        if not path.endswith(".md"):
            continue
        file_path = Path(path)
        if not file_path.is_file():
            continue
        content = file_path.read_text(encoding="utf-8", errors="replace")
        in_code_block = False
        for line_number, line in enumerate(content.splitlines(), start=1):
            if line.strip().startswith("```"):
                in_code_block = not in_code_block
                continue
            if in_code_block:
                continue
            for match in MD_LINK_RE.finditer(line):
                target = match.group(1).strip()
                if (
                    not target
                    or target.startswith(("http://", "https://", "mailto:", "#", "/"))
                    or "://" in target
                ):
                    continue
                target_without_anchor = target.split("#", 1)[0].split("?", 1)[0]
                if not target_without_anchor:
                    continue
                resolved = (file_path.parent / target_without_anchor).resolve()
                try:
                    relative_resolved = resolved.relative_to(Path.cwd().resolve()).as_posix()
                except ValueError:
                    continue
                if not resolved.exists() and relative_resolved not in tracked_set:
                    findings.append(
                        f"**[Broken Link]** `{path}:{line_number}` → `{target}` does not exist."
                    )

    # 2. Orphaned secrets/*.age files
    nix_text_chunks: list[str] = []
    for path in tracked_files:
        if path.endswith(".nix") and Path(path).is_file():
            nix_text_chunks.append(Path(path).read_text(encoding="utf-8", errors="replace"))
    all_nix_text = "\n".join(nix_text_chunks)

    for path in tracked_files:
        if path.startswith("secrets/") and path.endswith(".age"):
            basename = Path(path).name
            if basename not in all_nix_text:
                findings.append(
                    f"**[Orphaned Secret]** `{path}` is not referenced in any `.nix` file."
                )

    # 3. Repo-wide code hygiene checks
    for path in tracked_files:
        if not should_include_file(path) or not Path(path).is_file():
            continue
        content = Path(path).read_text(encoding="utf-8", errors="replace")

        if path.endswith(".lua"):
            for line_number, line in enumerate(content.splitlines(), start=1):
                if LUA_ANON_TABLE_FN_RE.match(line):
                    findings.append(
                        f"**[Lua Style]** `{path}:{line_number}` uses anonymous table function assignment (`{line.strip()}`)."
                    )

        if path.endswith(".nix") and (path.startswith("hosts/") or path.startswith("modules/")):
            for line_number, line in enumerate(content.splitlines(), start=1):
                if HARDCODED_ID_RE.match(line):
                    findings.append(
                        f"**[Hardcoded UID/GID]** `{path}:{line_number}` (`{line.strip()}`)."
                    )
                stripped = line.strip()
                if not stripped.startswith("#") and LEGACY_SHELL_RE.search(stripped):
                    findings.append(
                        f"**[Legacy Desktop Tool]** `{path}:{line_number}` references `{LEGACY_SHELL_RE.search(stripped).group(1)}`."
                    )

    return findings


def build_repo_inventory(tracked_files: list[str]) -> str:
    server_hosts = sorted(
        {
            Path(p).parts[2]
            for p in tracked_files
            if p.startswith("hosts/server/") and len(Path(p).parts) >= 3
        }
    )
    workstation_hosts = sorted(
        {
            Path(p).parts[2]
            for p in tracked_files
            if p.startswith("hosts/workstation/") and len(Path(p).parts) >= 3
        }
    )
    just_recipes: list[str] = []
    justfile_path = Path("justfile")
    if justfile_path.is_file():
        for line in justfile_path.read_text(encoding="utf-8").splitlines():
            match = re.match(r"^([a-zA-Z0-9_-]+)(?:\s+[^:]*)?:(?!=)", line)
            if match:
                just_recipes.append(match.group(1))

    ci_jobs: list[str] = []
    ci_path = Path(".gitlab-ci.yml")
    if ci_path.is_file():
        for line in ci_path.read_text(encoding="utf-8").splitlines():
            match = re.match(r"^([a-zA-Z0-9_-]+):", line)
            if match and match.group(1) not in ("default", "variables", "stages"):
                ci_jobs.append(match.group(1))

    return "\n".join(
        [
            f"- Server host directories (`hosts/server/`): {', '.join(server_hosts) or 'none'}",
            f"- Workstation host directories (`hosts/workstation/`): {', '.join(workstation_hosts) or 'none'}",
            f"- `justfile` recipes: {', '.join(just_recipes) or 'none'}",
            f"- `.gitlab-ci.yml` jobs: {', '.join(ci_jobs) or 'none'}",
        ]
    )


def pack_files_for_prompt(file_paths: list[str], budget_chars: int) -> tuple[str, int, int]:
    sections: list[str] = []
    used_chars = 0
    included_count = 0
    omitted_count = 0

    for path in file_paths:
        file_obj = Path(path)
        if not file_obj.is_file():
            continue
        text = file_obj.read_text(encoding="utf-8", errors="replace")
        if len(text) > MAX_FILE_CHARS:
            text = text[:MAX_FILE_CHARS] + f"\n[... truncated {len(text) - MAX_FILE_CHARS:,} chars ...]"
        block = f"### `{path}`\n```\n{text}\n```"
        if used_chars + len(block) > budget_chars:
            omitted_count += 1
            continue
        sections.append(block)
        used_chars += len(block) + 2
        included_count += 1

    return "\n\n".join(sections), included_count, omitted_count


def strip_thinking_blocks(content: str) -> str:
    stripped = content.lstrip()
    if stripped.startswith("<think>"):
        if "</think>" in stripped:
            return stripped.rsplit("</think>", 1)[1].strip()
        return ""
    return re.sub(r"<think>.*?</think>\s*", "", content, flags=re.DOTALL).strip()


def call_local_llm(
    api_url: str,
    model: str,
    timeout_seconds: int,
    max_tokens: int,
    enable_thinking: bool,
    system_prompt: str,
    user_prompt: str,
) -> str:
    payload = {
        "model": model,
        "temperature": 0.2,
        "max_tokens": max_tokens,
        "stream": True,
        "chat_template_kwargs": {"enable_thinking": enable_thinking},
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
    }
    request = urllib.request.Request(
        api_url,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    chunks: list[str] = []
    finish_reason = ""
    with urllib.request.urlopen(request, timeout=timeout_seconds) as response:
        for raw_line in response:
            line = raw_line.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            data = line[len("data:") :].strip()
            if data == "[DONE]":
                break
            try:
                event = json.loads(data)
            except json.JSONDecodeError:
                continue
            choices = event.get("choices") or []
            if not choices:
                continue
            if choices[0].get("finish_reason"):
                finish_reason = str(choices[0]["finish_reason"])
            delta = choices[0].get("delta") or {}
            text = delta.get("content")
            if text:
                chunks.append(text)

    cleaned = strip_thinking_blocks("".join(chunks))
    if not cleaned:
        if enable_thinking:
            print(
                f"==> [WARN] Thinking exhausted max_tokens={max_tokens} (finish_reason={finish_reason or 'unknown'}) "
                "before producing final content; retrying with thinking disabled...",
                file=sys.stderr,
            )
            return call_local_llm(
                api_url,
                model,
                timeout_seconds,
                max_tokens,
                False,
                system_prompt,
                user_prompt,
            )
        raise RuntimeError(f"Local LLM returned an empty response (finish_reason={finish_reason or 'unknown'}).")
    return cleaned


def run_domain_audit(
    domain: AuditDomain,
    file_paths: list[str],
    inventory: str,
    guidelines: str,
    api_url: str,
    model: str,
    timeout_seconds: int,
    max_tokens: int,
    enable_thinking: bool,
) -> str:
    packed, included_count, omitted_count = pack_files_for_prompt(file_paths, MAX_DOMAIN_CHARS)
    if not packed:
        return "_No matching files found for this domain._"

    system_parts = [
        f"You are a senior NixOS & homelab engineer performing a monthly audit of the **{domain.title}** domain.",
        domain.focus,
        "Respond in concise GitHub-flavored Markdown listing ONLY concrete, high-signal findings grouped under "
        "`**High**`, `**Medium**`, or `**Low**` bullets (omit empty severity levels). Cite exact `file:line` or symbol names. "
        "Skip style nitpicks, speculative preferences, and praise. If nothing genuinely needs fixing, write `No significant issues found.`",
    ]
    if guidelines:
        system_parts.append(f"Repository conventions (AGENTS.md):\n\n{guidelines}")

    user_parts = [
        f"Domain: {domain.title} ({included_count} files included, {omitted_count} omitted due to budget)",
    ]
    if domain.key == "docs-drift":
        user_parts.append(f"Authoritative Repository Inventory:\n{inventory}")
    user_parts.append(packed)

    print(
        f"==> [INFO] Auditing domain '{domain.key}' ({included_count} files, "
        f"omitted: {omitted_count}, thinking: {enable_thinking})..."
    )
    return call_local_llm(
        api_url=api_url,
        model=model,
        timeout_seconds=timeout_seconds,
        max_tokens=max_tokens,
        enable_thinking=enable_thinking,
        system_prompt="\n\n".join(system_parts),
        user_prompt="\n\n".join(user_parts),
    )


def gitlab_api_request(url: str, token: str, method: str = "GET", payload: dict | None = None) -> object:
    headers = {"PRIVATE-TOKEN": token}
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read().decode("utf-8"))


def upsert_audit_issue(title: str, description: str, marker: str) -> None:
    token = os.environ.get("GITLAB_AI_TOKEN", "").strip()
    api_base = os.environ.get("CI_API_V4_URL", "").strip()
    project_id = os.environ.get("CI_PROJECT_ID", "").strip()

    if not token:
        print("==> [INFO] GITLAB_AI_TOKEN is not set; skipping GitLab Issue creation (report logged above).")
        return
    if not (api_base and project_id):
        print("==> [INFO] Not running inside GitLab CI; skipping GitLab Issue creation.")
        return

    current_user = gitlab_api_request(f"{api_base}/user", token, method="GET")
    current_user_id = current_user.get("id") if isinstance(current_user, dict) else None

    issues_url = f"{api_base}/projects/{project_id}/issues"
    query = urllib.parse.urlencode({"state": "opened", "per_page": 50, "search": title})
    existing_issues = gitlab_api_request(f"{issues_url}?{query}", token, method="GET")

    existing_iid = None
    if isinstance(existing_issues, list):
        for issue in existing_issues:
            author_id = (issue.get("author") or {}).get("id")
            if current_user_id is not None and author_id != current_user_id:
                continue
            if marker in (issue.get("description") or ""):
                existing_iid = issue.get("iid")
                break

    payload = {
        "title": title,
        "description": description,
        "labels": "audit,maintenance",
    }
    if existing_iid is not None:
        gitlab_api_request(f"{issues_url}/{existing_iid}", token, method="PUT", payload=payload)
        print(f"==> [OK] Updated existing audit issue #{existing_iid}.")
    else:
        created = gitlab_api_request(issues_url, token, method="POST", payload=payload)
        created_iid = created.get("iid") if isinstance(created, dict) else "?"
        print(f"==> [OK] Created new audit issue #{created_iid}.")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Run monthly repo-wide code quality audit.")
    parser.add_argument(
        "--domain",
        action="append",
        choices=[d.key for d in AUDIT_DOMAINS],
        default=[],
        help="Run only specific domain pass(es) (default: all 5 domains).",
    )
    parser.add_argument(
        "--static-only",
        action="store_true",
        help="Run only deterministic static checks without calling the local LLM.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Print the audit report without creating/updating a GitLab Issue.",
    )
    return parser.parse_args()


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(line_buffering=True)
    args = parse_args()

    api_url = os.environ.get("AI_API_URL", DEFAULT_API_URL).strip() or DEFAULT_API_URL
    model = os.environ.get("AI_MODEL", DEFAULT_MODEL).strip() or DEFAULT_MODEL
    timeout_seconds = int(os.environ.get("AI_TIMEOUT_SECONDS", str(DEFAULT_TIMEOUT_SECONDS)))
    max_tokens = int(os.environ.get("AI_MAX_TOKENS", str(DEFAULT_MAX_TOKENS)))
    enable_thinking = os.environ.get("AI_ENABLE_THINKING", "true").strip().lower() in ("1", "true", "yes")

    tracked_files = list_tracked_files()
    inventory = build_repo_inventory(tracked_files)
    agents_path = Path("AGENTS.md")
    guidelines = (
        agents_path.read_text(encoding="utf-8")[:MAX_AGENTS_CHARS] if agents_path.is_file() else ""
    )

    static_findings = run_static_checks(tracked_files)
    month_label = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m")
    marker = f"<!-- ai-monthly-audit:{month_label} -->"
    issue_title = f"Monthly Code Quality Audit ({month_label})"

    sections: list[str] = [
        marker,
        f"Automated overnight codebase audit for `{month_label}`.",
        "## Deterministic Static Checks",
    ]
    if static_findings:
        sections.append("\n".join(f"- {item}" for item in static_findings))
    else:
        sections.append("All deterministic static checks passed.")

    selected_domains = (
        [d for d in AUDIT_DOMAINS if d.key in args.domain] if args.domain else list(AUDIT_DOMAINS)
    )

    had_llm_failure = False
    if not args.static_only:
        with preempt_comfyui():
            for domain in selected_domains:
                domain_files = files_for_domain(domain.key, tracked_files)
                try:
                    domain_result = run_domain_audit(
                        domain=domain,
                        file_paths=domain_files,
                        inventory=inventory,
                        guidelines=guidelines,
                        api_url=api_url,
                        model=model,
                        timeout_seconds=timeout_seconds,
                        max_tokens=max_tokens,
                        enable_thinking=enable_thinking,
                    )
                except (urllib.error.URLError, TimeoutError, RuntimeError) as error:
                    had_llm_failure = True
                    print(f"==> [WARN] Audit pass '{domain.key}' failed: {error}", file=sys.stderr)
                    domain_result = f"_Audit pass failed: `{error}`_"
                sections.append(f"## {domain.title}\n\n{domain_result}")

    commit_sha = os.environ.get("CI_COMMIT_SHORT_SHA", "").strip()
    job_url = os.environ.get("CI_JOB_URL", "").strip()
    footer_parts = [f"Model: `{model}` (thinking: `{enable_thinking}`)"]
    if commit_sha:
        footer_parts.append(f"Commit: `{commit_sha}`")
    if job_url:
        footer_parts.append(f"[CI Job]({job_url})")
    sections.append("---\n<sub>" + " · ".join(footer_parts) + "</sub>")

    report = "\n\n".join(sections)
    print("\n" + report + "\n")

    if args.dry_run:
        print("==> [INFO] Dry-run enabled; skipping GitLab Issue API call.")
        return 1 if had_llm_failure else 0

    try:
        upsert_audit_issue(issue_title, report, marker)
    except urllib.error.HTTPError as error:
        details = error.read().decode("utf-8", errors="replace").strip()
        print(f"==> [WARN] Failed to upsert GitLab Issue: {error} ({details})", file=sys.stderr)
        return 1
    except urllib.error.URLError as error:
        print(f"==> [WARN] Failed to upsert GitLab Issue: {error}", file=sys.stderr)
        return 1

    return 1 if had_llm_failure else 0


if __name__ == "__main__":
    sys.exit(main())
