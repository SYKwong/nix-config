---
title: Code Quality & Evaluation
description: Formatting, linting, flake evaluation, and conventional commit standards.
---

This guide outlines code formatting, linting, evaluation, and git conventions enforced across the `nix-config` repository.

---

## 1. Unified Formatting via `treefmt`

The repository uses [`treefmt-nix`](https://github.com/numtide/treefmt-nix) to provide unified, multi-language formatting and linting under a single command:

```bash
just format
```

### Supported Languages & Formatters (`treefmt/`):

- **Nix**: Linted and formatted using `deadnix`, `statix`, and `nixfmt`.
- **Bash / Shell scripts**: Linted and formatted via `shellcheck` and `shfmt`.
- **C / C++**: Formatted using `clang-format`.
- **Just**: Formatted using `just --fmt`.
- **Lua**: Formatted using `stylua`.
- **TOML**: Formatted using `toml-sort`.

**Markdown (`*.md`)** is intentionally decoupled from `nix fmt` so feature MRs stay free of Prettier table/list reformatting noise. Run `just format-md` on demand, or let the scheduled `format-markdown-mr` CI job (`RUN_MD_FORMAT=true`) open an auto-merging cleanup MR.

> [!NOTE]
> Auto-generated `hardware-configuration.nix` files are exempt from manual edits. Formatters and linters automatically skip or ignore auto-generated hardware configurations.

---

## 2. Flake Evaluation

Verify formatting and that all flake outputs evaluate cleanly without errors:

```bash
just check
```

This runs `nix fmt -- --fail-on-change` and `nix flake check --no-build`, verifying formatting as well as the integrity of all NixOS system closures, Home Manager configurations, and flake outputs. To evaluate a single host's toplevel derivation quickly, run `just eval [host]`.

---

## 3. Git Workflow & Conventional Commits

### Commit Workflow

The repository provides a streamlined git alias, `git lazy`, which formats code, stages changes, creates a commit, and pushes to upstream:

```bash
git lazy "<commit message>"
```

#### Under the Hood

The alias executes an inline shell function (defined as a one-liner in `home/cli/git.nix`, expanded below for readability) designed to balance automated code formatting with safety across heterogeneous Git repositories:

```bash
f() {
  # 1. Resolve repository root (supports invocation from any subdirectory)
  top="$(git rev-parse --show-toplevel 2>/dev/null)"

  # 2. Check for flake-based configuration
  if [ -f "$top/flake.nix" ]; then
    out="$( (cd "$top" && nix fmt) 2>&1 )"
    res=$?

    if [ $res -ne 0 ]; then
      case "$out" in
        # Suppress errors if the flake does not provide a formatter (e.g. treefmt-nix is not set up)
        *"does not provide attribute"*"formatter"*) ;;
        # Abort if formatting failed due to genuine syntax or evaluation errors
        *) echo "$out" >&2; return 1 ;;
      esac
    elif [ -n "$out" ]; then
      # Print formatter summary if successful
      echo "$out"
    fi
  fi

  # 3. Stage all modifications, commit with message, and push upstream
  git add -A && git commit -m "$1" && git push
}
```

#### Behavior Across Repository Types

| Repository Type                          | Formatting Behavior                        | Outcome                                              |
| :--------------------------------------- | :----------------------------------------- | :--------------------------------------------------- |
| **Flakes with a configured `formatter`** | Runs `nix fmt` from root, displays summary | Formats and commits if clean; aborts on syntax error |
| **Flakes without a `formatter`**         | Catches missing attribute error            | Silently skips formatting without errors and commits |
| **Non-Flake Repositories**               | Bypasses `nix fmt` step entirely           | Immediately stages, commits, and pushes              |

### Commit Message Conventions

Commit messages must strictly follow the **Conventional Commits** specification with a single-line format:

```text
<type>(<scope>): <short description>
```

#### Common Types:

- `feat`: A new host, module, application, or functional feature (e.g. `feat(hosts/mini-pc-k8): add network share`).
- `fix`: Bug fix or hardware quirk correction (e.g. `fix(audio): restrict ALSA card profile to physical jacks`).
- `docs`: Documentation updates or wiki enhancements (e.g. `docs(k8): document UEFI shell flashing steps`).
- `chore`: Maintenance, key rotations, or dependencies (e.g. `chore(secrets): rekey secrets for new host`).
- `refactor`: Code reorganization without functional changes.

---

## 4. Continuous Integration & Lockfile Policy

- **`flake.lock` Management:** The `flake.lock` file is managed by the daily scheduled CI job (`update-flake-mr`, triggered via `RUN_FLAKE_UPDATE=true`). Do not update or modify lockfiles locally unless you modified `flake.nix` or are running the dedicated `update-wallpaper` (`nwall` / `just wallpaper`) workflow for the private `wallpapers` input.
- **Minimal CI Container Discipline:** Non-Nix CI jobs (`alpine:latest` and `curlimages/curl:latest`) ship only POSIX `sh`. Use file redirection rather than piped subshells (so `exit 0` short-circuiting terminates the primary script) and declarative `nix eval` for read-only JSON inspection.
- **Automated Daily Flake Updates & MR Superseding:** `update-flake-mr` runs a full `nix flake update` across all flake inputs (including `wallpapers` via `runner`'s read-only deploy key) daily on the self-hosted `nix-runner`, short-circuiting if `flake.lock` is unchanged or if an open `flake-update-*` branch already has an identical `flake.lock`. When a new update is produced, it automatically closes any older unmerged `dependencies` merge requests and deletes their remote branches before creating the fresh update with `-o merge_request.auto_merge`. GitLab CI automatically runs `verify-flake` on `nix-runner` (building all fleet hosts + `shell-scripts` ShellChecks and capturing per-host `dix` closure diffs in `dix-diff.txt`), followed by `update-flake-mr-description` (`.gitlab/update-flake-mr-description.py`, non-blocking `allow_failure: true`) which appends a deterministic fleet package summary and collapsible per-host `dix diff` sections into the MR description via `GITLAB_AI_TOKEN` before GitLab squash-merges automatically (or blocks merge with the CI failure log if upstream `nixpkgs` breaks a build).

- **Pre-merge Verification:** GitLab CI runs `verify-flake` automatically on non-Draft merge requests touching `**/*.nix` or `flake.lock` (including `flake-update-*` MRs), comparing each fleet host's `toplevel.outPath` against the MR base commit so only hosts whose derivations actually changed are built and pushed to Attic (falling back to the full fleet if the base diff cannot be evaluated). Non-Nix changes (Markdown, Lua, Bash, TOML), Draft/WIP MRs, and locally verified `wallpaper-update-*` branches are set to `when: manual` (`allow_failure: true`).
- **Deterministic Policy Gate (`policy-check`):** A fast, blocking (`allow_failure: false`) GitLab CI job running `.gitlab/policy-check.py` on every merge request. Exits non-zero on hard policy violations: non-Conventional MR titles, manual edits to existing `hardware-configuration.nix` files, unauthorized `flake.lock` edits without `flake.nix` changes (outside `flake-update-*` / `wallpaper-update-*` branches, unless opted in with the `allow-lockfile-update` MR label for emergency manual bumps), anonymous Lua table-function assignments (`table.fn = function()`), and hardcoded numeric `uid`/`gid` assignments in `hosts/` or `modules/`. Emits non-blocking advisories when config/module files change without `*.md` updates or when `home/ai/antigravity.nix` is modified.
- **Local AI MR Helper (`ai-review` / `ai-triage-*`):** Non-blocking (`allow_failure: true`) GitLab CI jobs running `.gitlab/ai-review.py` against the local homelab LLM (`http://ai.home.arpa:8080/v1/chat/completions`, `qwen4`, with `AI_ENABLE_THINKING=true`, `AI_MAX_TOKENS=6144`, and automatic non-thinking retry fallback). On non-Draft MRs touching code/config/CI files (`**/*.{nix,py,sh,lua,toml,conf}`, `justfile`, `.gitlab-ci.yml`, `.github/**`), `ai-review` runs in parallel with `verify-flake`, embeds `.gitlab/policy-check.py` results in a `### Policy Checks` section, reviews the line-numbered `-U30` diff against `AGENTS.md` conventions (with a confidence rating), and posts validated inline diff discussions (with 1-click `suggestion` patches where applicable, deduplicated per `path:line`) via GitLab's MR Discussions API; docs-only MRs set `ai-review` to `when: manual`, and automated `flake-update-*` / `wallpaper-update-*` / `docs-format-*` MRs skip `ai-review` entirely. When `verify-flake` (including `flake-update-*` MRs) or `deploy-servers` (`main`) fails, `ai-triage-mr` / `ai-triage-deploy` (`when: on_failure`) fetches the failed job trace via the GitLab API and summarizes root cause and suggested fixes. When `GITLAB_AI_TOKEN` (a masked token with `api` scope) is configured in GitLab CI/CD variables, the helper upserts dedicated MR comments (`<!-- ai-review-bot -->` for reviews, `<!-- ai-triage-bot -->` for failure triage, `<!-- ai-inline-bot:<path>:<line> -->` for inline discussions) and posts a failure notice prompting a manual job retry if the local AI request fails; otherwise it logs the output to the job trace.
- **Overnight Monthly Codebase Audit (`monthly-audit`):** Scheduled non-blocking (`allow_failure: true`, `RUN_MONTHLY_AUDIT=true`) GitLab CI job running `.gitlab/monthly-audit.py`. Combines deterministic repo-wide checks (broken relative Markdown links, orphaned `secrets/*.age` files, hardcoded UIDs/GIDs, legacy Waybar/sway references, anonymous Lua table functions) with 5 domain-scoped `qwen4` passes (`servers`, `workstations`, `ci`, `secrets-provisioning`, `docs-drift`) running with thinking mode enabled (`AI_ENABLE_THINKING=true`), and upserts a single monthly GitLab Issue (`Monthly Code Quality Audit (YYYY-MM)`, labeled `audit,maintenance`) via `GITLAB_AI_TOKEN`.
- **Homelab Docs Sync (`sync-homelab-docs`):** Non-blocking (`allow_failure: true`) GitLab CI job running `.gitlab/sync-homelab-docs.py` on the weekly Sunday `03:30 America/Los_Angeles` schedule (`30 3 * * 0`, `RUN_HOMELAB_DOCS_SYNC=true`) or manually on `main` pushes touching `outputs.nix` / `hosts/server/**`. Compares the 5 Nix-backed pages in private `kk-homelab/homelab-docs` (`ipam.md`, `dns-proxy.md`, `network/index.md`, `hosts/index.md`, `hosts/services.md`) against ground-truth `nix-config` files using local `qwen4` (with `comfyui_preempt.py`) and opens a human-reviewed **Draft MR** via `GITLAB_AI_TOKEN` whenever real drift is detected.
- **Dual-Forge Architecture:** Fleet evaluations and automated maintenance bots run natively on GitLab CI, while GitHub Actions is restricted to non-critical installer ISO builds and documentation deployments. See [Split CI Architecture](/nix-config/split-ci/) for the complete rationale and operational model.
