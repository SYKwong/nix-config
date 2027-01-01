#!/usr/bin/env python3
"""Sync Nix-managed pages in kk-homelab/homelab-docs via local qwen4 Draft MRs."""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path

from comfyui_preempt import preempt_comfyui

DEFAULT_API_URL = "http://ai.home.arpa:8080/v1/chat/completions"
DEFAULT_MODEL = "qwen4"
DEFAULT_TIMEOUT_SECONDS = 300
DEFAULT_MAX_TOKENS = 6144
DEFAULT_DOCS_REPO = "kk-homelab/homelab-docs"
BRANCH_PREFIX = "homelab-docs-sync-"

# Strictly Nix-backed pages in homelab-docs; physical/manual pages are never touched.
SYNC_TARGETS: list[tuple[str, list[str]]] = [
    (
        "docs/network/ipam.md",
        [
            "outputs.nix",
            "hosts/server/dns/common.nix",
            "hosts/server/proxy/common.nix",
            "hosts/server/ssh-jump/common.nix",
            "hosts/server/ai/default.nix",
            "hosts/server/runner/default.nix",
            "hosts/server/unifi/default.nix",
        ],
    ),
    (
        "docs/network/dns-proxy.md",
        [
            "hosts/server/dns/common.nix",
            "hosts/server/proxy/common.nix",
            "hosts/server/proxy/routes.nix",
            "hosts/server/proxy/ddns.nix",
        ],
    ),
    (
        "docs/network/index.md",
        [
            "outputs.nix",
            "hosts/server/dns/common.nix",
            "hosts/server/proxy/routes.nix",
        ],
    ),
    (
        "docs/hosts/index.md",
        [
            "outputs.nix",
            "hosts/server/dns/common.nix",
            "hosts/server/ai/default.nix",
            "hosts/server/runner/default.nix",
            "hosts/server/runner/gitlab-runner.nix",
            "hosts/server/ha-apps/common.nix",
            "hosts/server/proxy/common.nix",
            "hosts/server/ssh-jump/common.nix",
            "hosts/server/unifi/default.nix",
        ],
    ),
    (
        "docs/hosts/services.md",
        [
            "hosts/server/proxy/routes.nix",
            "hosts/server/proxy/common.nix",
            "hosts/server/ha-apps/common.nix",
            "hosts/server/ha-apps/beszel.nix",
            "hosts/server/ha-apps/gatus.nix",
            "hosts/server/ha-apps/glance.nix",
            "hosts/server/dns/common.nix",
            "hosts/server/ai/default.nix",
            "hosts/server/runner/default.nix",
            "hosts/server/runner/gitlab-runner.nix",
            "hosts/server/ssh-jump/common.nix",
            "hosts/server/unifi/default.nix",
        ],
    ),
]

THINK_BLOCK_RE = re.compile(r"<think>.*?</think>", re.DOTALL)


def run_git(args: list[str], cwd: Path, check: bool = True) -> str:
    result = subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        capture_output=True,
        text=True,
        check=False,
    )
    if check and result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout


def load_nix_context(repo_root: Path, relative_paths: list[str]) -> str:
    sections: list[str] = []
    for rel_path in relative_paths:
        full_path = repo_root / rel_path
        if not full_path.is_file():
            continue
        content = full_path.read_text(encoding="utf-8", errors="replace").strip()
        sections.append(f"### `{rel_path}`\n```nix\n{content}\n```")
    return "\n\n".join(sections)


def strip_wrapping(text: str) -> str:
    cleaned = THINK_BLOCK_RE.sub("", text).strip()
    if "</think>" in cleaned:
        cleaned = cleaned.rsplit("</think>", 1)[1].strip()
    if cleaned.startswith("```"):
        lines = cleaned.splitlines()
        if len(lines) >= 2 and lines[-1].strip() == "```":
            cleaned = "\n".join(lines[1:-1]).strip()
    return cleaned


def call_local_llm(
    api_url: str,
    model: str,
    timeout_seconds: int,
    max_tokens: int,
    system_prompt: str,
    user_prompt: str,
) -> str:
    payload = {
        "model": model,
        "temperature": 0.1,
        "max_tokens": max_tokens,
        "stream": True,
        "chat_template_kwargs": {"enable_thinking": False},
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
            text = (choices[0].get("delta") or {}).get("content")
            if text:
                chunks.append(text)
    return strip_wrapping("".join(chunks))


def build_sync_prompts(target_rel_path: str, current_doc: str, nix_context: str) -> tuple[str, str]:
    system_prompt = "\n\n".join(
        [
            "You are a precise NixOS & homelab documentation maintainer syncing ONE Markdown file in `homelab-docs` against ground-truth `nix-config` source files.",
            "Strict rules:",
            "1. ONLY add, update, or remove Nix-managed hosts, static IPs, DNS records, Nginx proxy routes, ports, or services directly proven by the provided `nix-config` files.",
            "2. Preserve YAML frontmatter, headings, table structure, and ALL non-Nix entries verbatim (physical hardware, UniFi AP/switch rows, MAC addresses, TrueNAS stacks, PBS, retired services, and planned/reserved IP ranges).",
            "3. NEVER invent MAC addresses, hardware specs, switch ports, or unseen services.",
            "4. If the current Markdown file is ALREADY accurate and needs no factual updates, respond with the exact single token: NO_CHANGES",
            "5. Otherwise, respond ONLY with the complete updated Markdown file (starting with `---` frontmatter, no commentary, no outer markdown fences).",
        ]
    )
    user_prompt = (
        f"Target file: `{target_rel_path}`\n\n"
        f"## Current `{target_rel_path}`\n```markdown\n{current_doc}\n```\n\n"
        f"## Ground-Truth `nix-config` Files\n{nix_context}"
    )
    return system_prompt, user_prompt


def sync_single_doc(
    docs_root: Path,
    nix_root: Path,
    target_rel_path: str,
    nix_files: list[str],
    api_url: str,
    model: str,
    timeout_seconds: int,
    max_tokens: int,
) -> bool:
    doc_path = docs_root / target_rel_path
    if not doc_path.is_file():
        print(f"==> [WARN] Target doc missing in homelab-docs: {target_rel_path}", file=sys.stderr)
        return False

    current_doc = doc_path.read_text(encoding="utf-8")
    nix_context = load_nix_context(nix_root, nix_files)
    if not nix_context:
        return False

    system_prompt, user_prompt = build_sync_prompts(target_rel_path, current_doc, nix_context)
    print(f"==> [INFO] Checking {target_rel_path} against {len(nix_files)} Nix file(s)...")
    response = call_local_llm(api_url, model, timeout_seconds, max_tokens, system_prompt, user_prompt)

    if not response or response.strip() == "NO_CHANGES":
        print(f"==> [OK] {target_rel_path}: up to date.")
        return False

    if not response.startswith("---"):
        print(f"==> [WARN] Ignoring invalid response for {target_rel_path} (missing frontmatter).", file=sys.stderr)
        return False

    if len(response) < len(current_doc) * 0.5:
        print(
            f"==> [WARN] Ignoring suspiciously short response for {target_rel_path} "
            f"({len(response)} vs {len(current_doc)} chars).",
            file=sys.stderr,
        )
        return False

    updated_doc = response.rstrip() + "\n"
    if updated_doc == current_doc:
        print(f"==> [OK] {target_rel_path}: no textual changes.")
        return False

    doc_path.write_text(updated_doc, encoding="utf-8")
    print(f"==> [UPDATED] {target_rel_path}")
    return True


def push_draft_mr(docs_root: Path, changed_files: list[str]) -> None:
    today = datetime.date.today().isoformat()
    branch_name = f"{BRANCH_PREFIX}{today}"

    existing_heads = run_git(["ls-remote", "--heads", "origin", f"refs/heads/{BRANCH_PREFIX}*"], docs_root)
    existing_branches: list[str] = []
    for line in existing_heads.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[1].startswith("refs/heads/"):
            existing_branches.append(parts[1].removeprefix("refs/heads/"))

    for remote_branch in existing_branches:
        run_git(["fetch", "--depth", "1", "origin", f"refs/heads/{remote_branch}:refs/remotes/origin/{remote_branch}"], docs_root, check=False)
        diff_out = run_git(["diff", f"origin/{remote_branch}", "--", *changed_files], docs_root, check=False)
        if not diff_out.strip():
            print(f"==> [INFO] Existing open branch '{remote_branch}' already has identical doc updates; skipping MR.")
            return

    run_git(["config", "user.email", "ci-bot@gitlab.com"], docs_root)
    run_git(["config", "user.name", "Homelab Docs Sync Bot"], docs_root)
    run_git(["checkout", "-B", branch_name], docs_root)
    run_git(["add", "--", *changed_files], docs_root)
    run_git(["commit", "-m", f"docs: sync Nix-managed homelab docs ({today})"], docs_root)

    for remote_branch in existing_branches:
        if remote_branch != branch_name:
            print(f"==> [INFO] Deleting stale remote branch '{remote_branch}'...")
            run_git(["push", "origin", "--delete", remote_branch], docs_root, check=False)

    summary_lines = "\\n".join(f"- `{path}`" for path in changed_files)
    description = (
        f"Automated Draft MR generated by local `{DEFAULT_MODEL}` from `nix-config` (`{os.environ.get('CI_COMMIT_SHORT_SHA', 'local')}`).\\n\\n"
        f"Updated Nix-managed files:\\n{summary_lines}\\n\\n"
        "Please review the diff before marking ready and merging."
    )
    run_git(
        [
            "push",
            "-f",
            "origin",
            branch_name,
            "-o",
            "merge_request.create",
            "-o",
            "merge_request.draft",
            "-o",
            "merge_request.target=main",
            "-o",
            f"merge_request.title=Draft: docs: sync Nix-managed homelab docs ({today})",
            "-o",
            f"merge_request.description={description}",
            "-o",
            "merge_request.remove_source_branch",
        ],
        docs_root,
    )
    print(f"==> [OK] Opened Draft MR from '{branch_name}' on {DEFAULT_DOCS_REPO}.")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Sync Nix-managed pages in homelab-docs via local qwen4 Draft MRs.")
    parser.add_argument(
        "--homelab-docs-dir",
        type=Path,
        default=None,
        help="Use an existing local homelab-docs checkout instead of cloning from GitLab.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Run qwen4 checks and print git diff without committing or pushing an MR.",
    )
    return parser.parse_args()


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(line_buffering=True)

    args = parse_args()
    nix_root = Path.cwd()
    api_url = os.environ.get("AI_API_URL", DEFAULT_API_URL).strip() or DEFAULT_API_URL
    model = os.environ.get("AI_MODEL", DEFAULT_MODEL).strip() or DEFAULT_MODEL
    timeout_seconds = int(os.environ.get("AI_TIMEOUT_SECONDS", str(DEFAULT_TIMEOUT_SECONDS)))
    max_tokens = int(os.environ.get("AI_MAX_TOKENS", str(DEFAULT_MAX_TOKENS)))
    docs_repo = os.environ.get("HOMELAB_DOCS_REPO", DEFAULT_DOCS_REPO).strip() or DEFAULT_DOCS_REPO
    gitlab_host = os.environ.get("CI_SERVER_HOST", "gitlab.com").strip() or "gitlab.com"
    token = os.environ.get("GITLAB_AI_TOKEN", "").strip()

    temp_dir: tempfile.TemporaryDirectory[str] | None = None
    try:
        if args.homelab_docs_dir is not None:
            docs_root = args.homelab_docs_dir.expanduser().resolve()
        else:
            if not token:
                print("==> [ERROR] GITLAB_AI_TOKEN is required to clone/push homelab-docs.", file=sys.stderr)
                return 1
            temp_dir = tempfile.TemporaryDirectory(prefix="homelab-docs-sync-")
            docs_root = Path(temp_dir.name) / "homelab-docs"
            clone_url = f"https://oauth2:{token}@{gitlab_host}/{docs_repo}.git"
            print(f"==> [INFO] Cloning {docs_repo}...")
            subprocess.run(
                ["git", "clone", "--depth", "1", clone_url, str(docs_root)],
                check=True,
                stdout=subprocess.DEVNULL,
            )

        changed_files: list[str] = []
        with preempt_comfyui():
            for target_rel_path, nix_files in SYNC_TARGETS:
                try:
                    if sync_single_doc(
                        docs_root,
                        nix_root,
                        target_rel_path,
                        nix_files,
                        api_url,
                        model,
                        timeout_seconds,
                        max_tokens,
                    ):
                        changed_files.append(target_rel_path)
                except (urllib.error.URLError, TimeoutError, RuntimeError, OSError, ValueError) as error:
                    print(f"==> [WARN] Failed syncing {target_rel_path}: {error}", file=sys.stderr)

        if not changed_files:
            print("==> [OK] All Nix-managed homelab-docs pages are already in sync.")
            return 0

        if args.dry_run:
            print("\n" + run_git(["diff", "--", *changed_files], docs_root, check=False))
            print("==> [INFO] Dry-run enabled; skipping commit and Draft MR push.")
            return 0

        push_draft_mr(docs_root, changed_files)
        return 0
    finally:
        if temp_dir is not None:
            temp_dir.cleanup()


if __name__ == "__main__":
    sys.exit(main())
