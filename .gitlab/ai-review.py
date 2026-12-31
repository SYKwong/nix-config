#!/usr/bin/env python3
"""GitLab CI helper that posts concise local-LLM MR reviews and flake-update summaries."""

import argparse
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path

from comfyui_preempt import preempt_comfyui

COMMENT_MARKER = "<!-- ai-review-bot -->"
TRIAGE_MARKER = "<!-- ai-triage-bot -->"
INLINE_MARKER_PREFIX = "<!-- ai-inline-bot:"
DEFAULT_API_URL = "http://ai.home.arpa:8080/v1/chat/completions"
DEFAULT_MODEL = "qwen4"
DEFAULT_TIMEOUT_SECONDS = 300
DEFAULT_MAX_TOKENS = 2048
MAX_INPUT_CHARS = 120_000
MAX_TRACE_CHARS_PER_JOB = 40_000
MAX_AGENTS_CHARS = 16_000
MAX_INLINE_COMMENTS = 8
ANSI_ESCAPE_RE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\r")
HUNK_HEADER_RE = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@")
INLINE_JSON_BLOCK_RE = re.compile(r"```ai-inline-json\s*(.*?)\s*```", flags=re.DOTALL)


@dataclass
class InlineComment:
    path: str
    line: int
    body: str
    suggestion: str = ""


def run_git(arguments: list[str], check: bool = True) -> str:
    completed = subprocess.run(
        ["git", *arguments],
        capture_output=True,
        text=True,
        check=False,
    )
    if check and completed.returncode != 0:
        raise RuntimeError(
            f"git {' '.join(arguments)} failed ({completed.returncode}): {completed.stderr.strip()}"
        )
    return completed.stdout


def truncate_text(text: str, limit: int, label: str) -> str:
    if len(text) <= limit:
        return text
    omitted_chars = len(text) - limit
    return f"{text[:limit]}\n\n[... {label} truncated: {omitted_chars:,} characters omitted ...]"


def tail_text(text: str, limit: int, label: str) -> str:
    if len(text) <= limit:
        return text
    omitted_chars = len(text) - limit
    return f"[... earlier {label} truncated: {omitted_chars:,} characters omitted ...]\n\n{text[-limit:]}"


def strip_ansi(text: str) -> str:
    return ANSI_ESCAPE_RE.sub("", text)


def strip_thinking_blocks(content: str) -> str:
    stripped = content.lstrip()
    if stripped.startswith("<think>"):
        if "</think>" in stripped:
            return stripped.rsplit("</think>", 1)[1].strip()
        return ""
    return re.sub(r"<think>.*?</think>\s*", "", content, flags=re.DOTALL).strip()


def resolve_base_ref(explicit_base_ref: str | None) -> str:
    if explicit_base_ref:
        return explicit_base_ref

    ci_base_sha = os.environ.get("CI_MERGE_REQUEST_DIFF_BASE_SHA", "").strip()
    if ci_base_sha:
        completed = subprocess.run(
            ["git", "fetch", "--depth=1", "origin", ci_base_sha],
            capture_output=True,
            text=True,
            check=False,
        )
        if completed.returncode != 0:
            print(
                f"==> [WARN] Failed to fetch base SHA {ci_base_sha}: {completed.stderr.strip()}",
                file=sys.stderr,
            )
        return ci_base_sha

    return "HEAD~1"


def read_repo_guidelines() -> str:
    agents_path = Path("AGENTS.md")
    if not agents_path.is_file():
        return ""
    return truncate_text(agents_path.read_text(encoding="utf-8"), MAX_AGENTS_CHARS, "AGENTS.md")


def run_policy_checks(base_ref: str) -> str:
    script_path = Path(".gitlab/policy-check.py")
    if not script_path.is_file():
        return ""
    completed = subprocess.run(
        [sys.executable, str(script_path), "--base-ref", base_ref, "--format", "markdown"],
        capture_output=True,
        text=True,
        check=False,
    )
    return completed.stdout.strip()


def annotate_diff_with_line_numbers(raw_diff: str) -> tuple[str, dict[str, set[int]]]:
    annotated_lines: list[str] = []
    valid_new_lines: dict[str, set[int]] = {}
    current_path = ""
    current_new_line = 0

    for line in raw_diff.splitlines():
        if line.startswith("+++ b/"):
            current_path = line[len("+++ b/") :]
            valid_new_lines.setdefault(current_path, set())
            annotated_lines.append(line)
            continue
        if line.startswith("+++ /dev/null"):
            current_path = ""
            annotated_lines.append(line)
            continue
        if line.startswith("--- ") or line.startswith("diff --git "):
            annotated_lines.append(line)
            continue

        hunk_match = HUNK_HEADER_RE.match(line)
        if hunk_match:
            current_new_line = int(hunk_match.group(1))
            annotated_lines.append(line)
            continue

        if current_path and current_new_line > 0:
            if line.startswith("+"):
                valid_new_lines[current_path].add(current_new_line)
                annotated_lines.append(f"L{current_new_line}: {line}")
                current_new_line += 1
                continue
            if line.startswith(" "):
                valid_new_lines[current_path].add(current_new_line)
                annotated_lines.append(f"L{current_new_line}: {line}")
                current_new_line += 1
                continue

        annotated_lines.append(line)

    return "\n".join(annotated_lines), valid_new_lines


def extract_inline_comments(
    markdown_text: str,
    valid_new_lines: dict[str, set[int]],
) -> tuple[str, list[InlineComment]]:
    match = INLINE_JSON_BLOCK_RE.search(markdown_text)
    if not match:
        return markdown_text.strip(), []

    cleaned_markdown = INLINE_JSON_BLOCK_RE.sub("", markdown_text).strip()
    raw_json = match.group(1).strip()
    try:
        parsed = json.loads(raw_json)
    except json.JSONDecodeError as error:
        print(f"==> [WARN] Ignoring malformed ai-inline-json block: {error}", file=sys.stderr)
        return cleaned_markdown, []

    if not isinstance(parsed, list):
        return cleaned_markdown, []

    comments: list[InlineComment] = []
    seen_targets: set[tuple[str, int]] = set()
    for item in parsed:
        if not isinstance(item, dict):
            continue
        path = str(item.get("path") or "").strip().removeprefix("./").removeprefix("b/")
        body = str(item.get("body") or "").strip()
        suggestion = str(item.get("suggestion") or "").rstrip("\n")
        try:
            line = int(item.get("line"))
        except (TypeError, ValueError):
            continue

        if not path or not body:
            continue
        if line not in valid_new_lines.get(path, set()):
            continue
        if (path, line) in seen_targets:
            continue

        seen_targets.add((path, line))
        comments.append(InlineComment(path=path, line=line, body=body, suggestion=suggestion))
        if len(comments) >= MAX_INLINE_COMMENTS:
            break

    return cleaned_markdown, comments


def build_review_messages(base_ref: str, policy_summary: str) -> tuple[str, str, dict[str, set[int]]]:
    diff_stat = run_git(["diff", "--stat", f"{base_ref}...HEAD"], check=False).strip()
    raw_diff = run_git(
        ["diff", "-U30", f"{base_ref}...HEAD", "--", ".", ":!flake.lock", ":!*.age"],
        check=False,
    ).strip()

    if not raw_diff and not diff_stat:
        return "", "", {}

    annotated_diff, valid_new_lines = annotate_diff_with_line_numbers(raw_diff)
    mr_title = os.environ.get("CI_MERGE_REQUEST_TITLE", "").strip()
    mr_description = os.environ.get("CI_MERGE_REQUEST_DESCRIPTION", "").strip()
    guidelines = read_repo_guidelines()

    system_parts = [
        "You are a concise, senior NixOS & homelab infrastructure code reviewer.",
        "Review the merge request diff and respond in clean GitHub-flavored Markdown with exactly these sections:",
        "### Confidence\nStart with `**High**`, `**Medium**`, or `**Low**` followed by a one-sentence rationale "
        "(use **High** for self-contained diffs with clear behavior, **Medium** when cross-file or runtime context is unseen, "
        "and **Low** if the diff was truncated or depends heavily on external/hardware state).",
        "### Summary\n2-4 short bullets describing what changed.",
        "### Findings\nOnly report concrete, high-confidence bugs, broken logic, security/firewall/systemd pitfalls, or convention violations "
        "directly proven by the diff. Cite exact file paths. "
        "NEVER speculate about unseen code (such as inherited YAML templates via `extends:`, helpers defined outside the diff, or runtime availability), "
        "NEVER guess Nix/systemd/regex semantics you are not 100% certain of, and skip style nitpicks, future-proofing advice, and praise. "
        "Reporting `No issues found.` is strongly preferred over weak, speculative, or low-confidence findings.",
        "### Verification\n1-2 targeted commands or runtime checks worth verifying (omit section if nothing non-obvious).",
        "If (and only if) you have high-confidence, provable bug/fix findings tied to specific `L<num>:` lines in the diff, "
        "append a single fenced block at the very end using the exact language tag `ai-inline-json` containing a JSON array of objects:\n"
        '```ai-inline-json\n[{"path": "relative/path", "line": 42, "body": "Concise issue explanation.", "suggestion": "optional exact replacement for that single line"}]\n```\n'
        "Rules for `ai-inline-json`: omit the block if there are no provable line-specific bugs; `line` must be an exact `L<num>:` integer from the diff; "
        "only set `suggestion` when you are 100% sure of the exact single-line replacement (preserving indentation and semantics), otherwise omit `suggestion` or set it to `\"\"`.",
        "Be direct and brief; never repeat the diff verbatim.",
    ]
    if guidelines:
        system_parts.append(f"Repository conventions (AGENTS.md):\n\n{guidelines}")

    user_parts = []
    if mr_title:
        user_parts.append(f"MR Title: {mr_title}")
    if mr_description:
        user_parts.append(f"MR Description:\n{truncate_text(mr_description, 4000, 'description')}")
    if diff_stat:
        user_parts.append(f"Diff Stat:\n```\n{diff_stat}\n```")
    if policy_summary:
        user_parts.append(f"Deterministic Policy Check Output (already shown to the author):\n{policy_summary}")
    if annotated_diff:
        user_parts.append(
            "Diff with new-file line numbers (`L<num>:`, excluding flake.lock and *.age):\n```diff\n"
            f"{truncate_text(annotated_diff, MAX_INPUT_CHARS, 'diff')}\n```"
        )

    return "\n\n".join(system_parts), "\n\n".join(user_parts), valid_new_lines


def build_flake_update_messages(base_ref: str, dix_diff_path: Path) -> tuple[str, str]:
    dix_diff = ""
    if dix_diff_path.is_file():
        dix_diff = dix_diff_path.read_text(encoding="utf-8").strip()

    flake_lock_diff = ""
    if not dix_diff:
        flake_lock_diff = run_git(["diff", f"{base_ref}...HEAD", "--", "flake.lock"], check=False).strip()

    if not dix_diff and not flake_lock_diff:
        return "", ""

    system_prompt = "\n\n".join(
        [
            "You are a concise NixOS release analyst summarizing an automated `flake.lock` update merge request.",
            "Respond in clean GitHub-flavored Markdown with exactly these sections:",
            "### Risk Level\nStart with `**Low**`, `**Medium**`, or `**High**` followed by a one-sentence rationale.",
            "### Notable Package Changes\nGroup the most impactful upgrades (kernel, systemd, NixOS/boot, Hyprland/Mesa/desktop, networking/DNS/Caddy, AI/CI tools, or major version bumps). Ignore minor transitive library churn.",
            "### Watch-outs\nNote reboot triggers (kernel/initrd/firmware), breaking config changes, or state `No manual action expected.`",
            "Keep the entire response under ~250 words so it can be scanned in 10 seconds.",
        ]
    )

    if dix_diff:
        user_prompt = (
            "Per-host `dix diff` package closure changes:\n```text\n"
            f"{truncate_text(dix_diff, MAX_INPUT_CHARS, 'dix diff')}\n```"
        )
    else:
        user_prompt = (
            "No `dix diff` artifact was produced; raw `flake.lock` diff:\n```diff\n"
            f"{truncate_text(flake_lock_diff, MAX_INPUT_CHARS, 'flake.lock diff')}\n```"
        )

    return system_prompt, user_prompt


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
    looks_incomplete = not cleaned or finish_reason == "length" or "### " not in cleaned
    if looks_incomplete:
        if enable_thinking:
            print(
                f"==> [WARN] Thinking output incomplete (len={len(cleaned)}, finish_reason={finish_reason or 'unknown'}); "
                "retrying with thinking disabled...",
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
        if not cleaned:
            raise RuntimeError(f"Local LLM returned an empty response (finish_reason={finish_reason or 'unknown'}).")
    return cleaned


def gitlab_api_request(url: str, token: str, method: str = "GET", payload: dict | None = None) -> object:
    headers = {"PRIVATE-TOKEN": token}
    data = None
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode("utf-8")

    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read().decode("utf-8"))


def gitlab_api_text(url: str, token: str) -> str:
    request = urllib.request.Request(url, headers={"PRIVATE-TOKEN": token}, method="GET")
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read().decode("utf-8", errors="replace")


def fetch_failed_job_traces(target_job_names: list[str]) -> list[tuple[str, str, str]]:
    token = os.environ.get("GITLAB_AI_TOKEN", "").strip()
    api_base = os.environ.get("CI_API_V4_URL", "").strip()
    project_id = os.environ.get("CI_PROJECT_ID", "").strip()
    pipeline_id = os.environ.get("CI_PIPELINE_ID", "").strip()
    current_job_id = os.environ.get("CI_JOB_ID", "").strip()

    if not (token and api_base and project_id and pipeline_id):
        print("==> [WARN] Missing GitLab API context or GITLAB_AI_TOKEN; cannot fetch failed job traces.", file=sys.stderr)
        return []

    jobs_url = f"{api_base}/projects/{project_id}/pipelines/{pipeline_id}/jobs?scope[]=failed&per_page=100"
    jobs = gitlab_api_request(jobs_url, token, method="GET")
    if not isinstance(jobs, list):
        return []

    target_set = set(target_job_names)
    selected_jobs = []
    for job in jobs:
        job_id = str(job.get("id", ""))
        job_name = job.get("name") or ""
        if job_id == current_job_id or job_name.startswith("ai-"):
            continue
        if target_set and job_name not in target_set:
            continue
        selected_jobs.append(job)

    traces: list[tuple[str, str, str]] = []
    for job in selected_jobs:
        job_id = str(job.get("id", ""))
        job_name = job.get("name") or f"job-{job_id}"
        job_url = job.get("web_url") or ""
        trace_url = f"{api_base}/projects/{project_id}/jobs/{job_id}/trace"
        raw_trace = gitlab_api_text(trace_url, token)
        clean_trace = tail_text(strip_ansi(raw_trace).strip(), MAX_TRACE_CHARS_PER_JOB, f"{job_name} log")
        if clean_trace:
            traces.append((job_name, job_url, clean_trace))

    return traces


def build_triage_messages(
    base_ref: str,
    log_file: Path | None,
    target_job_names: list[str],
) -> tuple[str, str]:
    traces: list[tuple[str, str, str]] = []
    if log_file is not None:
        if not log_file.is_file():
            raise RuntimeError(f"Log file not found: {log_file}")
        raw_log = log_file.read_text(encoding="utf-8", errors="replace")
        clean_log = tail_text(strip_ansi(raw_log).strip(), MAX_TRACE_CHARS_PER_JOB, log_file.name)
        if clean_log:
            traces.append((log_file.name, "", clean_log))
    else:
        traces = fetch_failed_job_traces(target_job_names)

    if not traces:
        return "", ""

    diff_stat = run_git(["diff", "--stat", f"{base_ref}...HEAD"], check=False).strip()
    mr_title = os.environ.get("CI_MERGE_REQUEST_TITLE", "").strip()

    system_prompt = "\n\n".join(
        [
            "You are a concise, senior NixOS & GitLab CI failure triager.",
            "Analyze the failed CI job log(s) and respond in clean GitHub-flavored Markdown with exactly these sections:",
            "### Confidence\nStart with `**High**`, `**Medium**`, or `**Low**` followed by a one-sentence rationale.",
            "### Root Cause\n1-3 concise sentences identifying the exact failing derivation, Nix attribute, formatter diff, ShellCheck error, or SSH/deploy failure. Cite exact file paths, package names, or error lines.",
            "### Suggested Fix\nConcrete minimal fix or exact command to reproduce/resolve locally.",
            "Never dump large raw log blocks back verbatim; stay brief and actionable.",
        ]
    )

    user_parts = []
    if mr_title:
        user_parts.append(f"MR Title: {mr_title}")
    if diff_stat:
        user_parts.append(f"Changed Files:\n```\n{diff_stat}\n```")

    log_sections = []
    for job_name, job_url, clean_trace in traces:
        header = f"Failed job: `{job_name}`" + (f" ({job_url})" if job_url else "")
        log_sections.append(f"{header}\n```text\n{clean_trace}\n```")

    user_parts.append(truncate_text("\n\n".join(log_sections), MAX_INPUT_CHARS, "failed job logs"))
    return system_prompt, "\n\n".join(user_parts)


def format_inline_comment(comment: InlineComment) -> str:
    marker = f"{INLINE_MARKER_PREFIX}{comment.path}:{comment.line} -->"
    parts = [marker, comment.body]
    if comment.suggestion:
        parts.append(f"```suggestion:-0+0\n{comment.suggestion}\n```")
    return "\n\n".join(parts)


def post_inline_discussions(inline_comments: list[InlineComment]) -> None:
    if not inline_comments:
        return

    token = os.environ.get("GITLAB_AI_TOKEN", "").strip()
    api_base = os.environ.get("CI_API_V4_URL", "").strip()
    project_id = os.environ.get("CI_PROJECT_ID", "").strip()
    mr_iid = os.environ.get("CI_MERGE_REQUEST_IID", "").strip()

    if not (token and api_base and project_id and mr_iid):
        return

    mr_url = f"{api_base}/projects/{project_id}/merge_requests/{mr_iid}"
    mr_data = gitlab_api_request(mr_url, token, method="GET")
    diff_refs = mr_data.get("diff_refs") if isinstance(mr_data, dict) else None
    if not isinstance(diff_refs, dict):
        print("==> [WARN] MR diff_refs unavailable; skipping inline discussions.", file=sys.stderr)
        return

    base_sha = diff_refs.get("base_sha")
    start_sha = diff_refs.get("start_sha")
    head_sha = diff_refs.get("head_sha")
    if not (base_sha and start_sha and head_sha):
        print("==> [WARN] Incomplete MR diff_refs SHAs; skipping inline discussions.", file=sys.stderr)
        return

    current_user = gitlab_api_request(f"{api_base}/user", token, method="GET")
    current_user_id = current_user.get("id") if isinstance(current_user, dict) else None

    discussions_url = f"{mr_url}/discussions"
    existing_discussions = gitlab_api_request(f"{discussions_url}?per_page=100", token, method="GET")
    existing_markers: set[str] = set()
    if isinstance(existing_discussions, list):
        for discussion in existing_discussions:
            for note in discussion.get("notes") or []:
                author_id = (note.get("author") or {}).get("id")
                if current_user_id is not None and author_id != current_user_id:
                    continue
                body = note.get("body") or ""
                if INLINE_MARKER_PREFIX in body:
                    first_line = body.splitlines()[0].strip()
                    existing_markers.add(first_line)

    posted_count = 0
    for comment in inline_comments:
        marker = f"{INLINE_MARKER_PREFIX}{comment.path}:{comment.line} -->"
        if marker in existing_markers:
            continue

        payload = {
            "body": format_inline_comment(comment),
            "position": {
                "position_type": "text",
                "base_sha": base_sha,
                "start_sha": start_sha,
                "head_sha": head_sha,
                "old_path": comment.path,
                "new_path": comment.path,
                "new_line": comment.line,
            },
        }
        try:
            gitlab_api_request(discussions_url, token, method="POST", payload=payload)
            posted_count += 1
        except urllib.error.HTTPError as error:
            details = error.read().decode("utf-8", errors="replace").strip()
            print(
                f"==> [WARN] Failed to post inline discussion on {comment.path}:{comment.line}: {error} ({details})",
                file=sys.stderr,
            )

    if posted_count:
        print(f"==> [OK] Posted {posted_count} inline diff comment(s).")


def upsert_mr_comment(body: str, marker: str) -> None:
    token = os.environ.get("GITLAB_AI_TOKEN", "").strip()
    api_base = os.environ.get("CI_API_V4_URL", "").strip()
    project_id = os.environ.get("CI_PROJECT_ID", "").strip()
    mr_iid = os.environ.get("CI_MERGE_REQUEST_IID", "").strip()

    if not token:
        print("==> [INFO] GITLAB_AI_TOKEN is not set; skipping MR comment (output logged above).")
        return

    if not (api_base and project_id and mr_iid):
        print("==> [INFO] Not running inside a GitLab MR pipeline; skipping MR comment.")
        return

    current_user = gitlab_api_request(f"{api_base}/user", token, method="GET")
    current_user_id = current_user.get("id") if isinstance(current_user, dict) else None

    notes_url = f"{api_base}/projects/{project_id}/merge_requests/{mr_iid}/notes"
    existing_notes = gitlab_api_request(f"{notes_url}?per_page=100", token, method="GET")
    existing_note_id = None
    if isinstance(existing_notes, list):
        for note in existing_notes:
            author_id = (note.get("author") or {}).get("id")
            if current_user_id is not None and author_id != current_user_id:
                continue
            if marker in (note.get("body") or ""):
                existing_note_id = note.get("id")
                break

    if existing_note_id is not None:
        gitlab_api_request(f"{notes_url}/{existing_note_id}", token, method="PUT", payload={"body": body})
        print(f"==> [OK] Updated existing MR comment (note #{existing_note_id}).")
    else:
        gitlab_api_request(notes_url, token, method="POST", payload={"body": body})
        print("==> [OK] Posted new MR comment.")


def comment_marker_for_mode(mode: str) -> str:
    return TRIAGE_MARKER if mode == "triage" else COMMENT_MARKER


def format_comment(review_markdown: str, mode: str, model: str, policy_summary: str = "") -> str:
    headings = {
        "flake-update": "AI Flake Update Summary",
        "triage": "AI CI Failure Triage",
        "review": "AI Merge Request Review",
    }
    heading = headings.get(mode, "AI Merge Request Review")
    marker = comment_marker_for_mode(mode)
    commit_sha = os.environ.get("CI_COMMIT_SHORT_SHA", "").strip()
    job_url = os.environ.get("CI_JOB_URL", "").strip()

    footer_parts = [f"Model: `{model}`"]
    if commit_sha:
        footer_parts.append(f"Commit: `{commit_sha}`")
    if job_url:
        footer_parts.append(f"[CI Job]({job_url})")

    footer = " · ".join(footer_parts)
    policy_block = f"### Policy Checks\n{policy_summary}\n\n" if policy_summary else ""
    return f"{marker}\n## {heading}\n\n{policy_block}{review_markdown}\n\n---\n<sub>{footer}</sub>"


def resolve_mode(requested_mode: str, dix_diff_path: Path) -> str:
    if requested_mode != "auto":
        return requested_mode

    branch_name = os.environ.get("CI_MERGE_REQUEST_SOURCE_BRANCH_NAME", "")
    if branch_name.startswith("flake-update-") or (dix_diff_path.is_file() and dix_diff_path.stat().st_size > 0):
        return "flake-update"
    return "review"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Run local-LLM MR review, flake-update summary, or CI failure triage.")
    parser.add_argument(
        "--mode",
        choices=("auto", "review", "flake-update", "triage"),
        default="auto",
        help="Review mode (default: auto-detect from branch name / dix-diff artifact).",
    )
    parser.add_argument(
        "--dix-diff",
        type=Path,
        default=Path("dix-diff.txt"),
        help="Path to dix diff output file for flake-update mode.",
    )
    parser.add_argument(
        "--log-file",
        type=Path,
        default=None,
        help="Local failed-job log file for triage mode (overrides GitLab API trace fetch).",
    )
    parser.add_argument(
        "--failed-job",
        action="append",
        default=[],
        help="Limit triage mode to specific failed job name(s) in the current pipeline.",
    )
    parser.add_argument(
        "--base-ref",
        default=None,
        help="Override git base ref (useful for local dry-runs).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Print generated review without posting to GitLab.",
    )
    return parser.parse_args()


def format_failure_markdown(error: Exception) -> str:
    job_name = os.environ.get("CI_JOB_NAME", "").strip() or "ai-review"
    job_url = os.environ.get("CI_JOB_URL", "").strip()
    retry_target = f"[`{job_name}`]({job_url})" if job_url else f"`{job_name}`"
    return "\n\n".join(
        [
            "> [!WARNING]\n> Local AI execution failed; no automated review was generated for this commit.",
            f"**Error:** `{error}`",
            f"Please manually re-run the {retry_target} job in the pipeline once the local AI server is available.",
        ]
    )


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(line_buffering=True)
    args = parse_args()
    api_url = os.environ.get("AI_API_URL", DEFAULT_API_URL).strip() or DEFAULT_API_URL
    model = os.environ.get("AI_MODEL", DEFAULT_MODEL).strip() or DEFAULT_MODEL
    timeout_seconds = int(os.environ.get("AI_TIMEOUT_SECONDS", str(DEFAULT_TIMEOUT_SECONDS)))
    max_tokens = int(os.environ.get("AI_MAX_TOKENS", str(DEFAULT_MAX_TOKENS)))
    enable_thinking = os.environ.get("AI_ENABLE_THINKING", "false").strip().lower() in ("1", "true", "yes")

    mode = resolve_mode(args.mode, args.dix_diff)
    base_ref = resolve_base_ref(args.base_ref)

    policy_summary = ""
    valid_new_lines: dict[str, set[int]] = {}
    try:
        if mode == "flake-update":
            system_prompt, user_prompt = build_flake_update_messages(base_ref, args.dix_diff)
        elif mode == "triage":
            system_prompt, user_prompt = build_triage_messages(base_ref, args.log_file, args.failed_job)
        else:
            policy_summary = run_policy_checks(base_ref)
            system_prompt, user_prompt, valid_new_lines = build_review_messages(base_ref, policy_summary)
    except (urllib.error.URLError, RuntimeError) as error:
        print(f"==> [WARN] Failed to gather context for '{mode}': {error}", file=sys.stderr)
        return 1

    if not user_prompt:
        print(f"==> [INFO] No reviewable input found for mode '{mode}'; skipping.")
        return 0

    print(
        f"==> [INFO] Requesting {mode} from {api_url} "
        f"(model: {model}, max_tokens: {max_tokens}, thinking: {enable_thinking})..."
    )
    try:
        with preempt_comfyui():
            raw_markdown = call_local_llm(
                api_url,
                model,
                timeout_seconds,
                max_tokens,
                enable_thinking,
                system_prompt,
                user_prompt,
            )
    except (urllib.error.URLError, TimeoutError, RuntimeError) as error:
        print(f"==> [WARN] Local AI request failed: {error}", file=sys.stderr)
        failure_body = format_comment(format_failure_markdown(error), mode, model, policy_summary)
        print("\n" + failure_body + "\n")
        if not args.dry_run:
            try:
                upsert_mr_comment(failure_body, comment_marker_for_mode(mode))
            except urllib.error.HTTPError as post_error:
                details = post_error.read().decode("utf-8", errors="replace").strip()
                print(
                    f"==> [WARN] Failed to post failure notice to GitLab MR: {post_error} ({details})",
                    file=sys.stderr,
                )
            except urllib.error.URLError as post_error:
                print(f"==> [WARN] Failed to post failure notice to GitLab MR: {post_error}", file=sys.stderr)
        return 1

    inline_comments: list[InlineComment] = []
    if mode == "review":
        review_markdown, inline_comments = extract_inline_comments(raw_markdown, valid_new_lines)
    else:
        review_markdown = raw_markdown

    comment_body = format_comment(review_markdown, mode, model, policy_summary)
    print("\n" + comment_body + "\n")

    if inline_comments:
        print(f"==> [INFO] Extracted {len(inline_comments)} inline diff comment(s):")
        for comment in inline_comments:
            print(f"\n--- {comment.path}:{comment.line} ---\n{format_inline_comment(comment)}\n")

    if args.dry_run:
        print("==> [INFO] Dry-run enabled; skipping GitLab API call.")
        return 0

    try:
        upsert_mr_comment(comment_body, comment_marker_for_mode(mode))
        if mode == "review" and inline_comments:
            post_inline_discussions(inline_comments)
    except urllib.error.HTTPError as error:
        details = error.read().decode("utf-8", errors="replace").strip()
        print(f"==> [WARN] Failed to post GitLab MR comment: {error} ({details})", file=sys.stderr)
        return 1
    except urllib.error.URLError as error:
        print(f"==> [WARN] Failed to post GitLab MR comment: {error}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
