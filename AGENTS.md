# Repository Guidelines

## NixOS & Repository Conventions

- Dependencies: `flake.lock` is managed strictly by CI; do not update or modify locks locally unless `flake.nix` was modified.
- Formatting: Format code with `just format` (wraps `nix fmt`). It currently supports bash/sh, c/c++, just, lua, nix, and toml (Markdown is decoupled to keep MR diffs clean; run `just format-md` on demand or rely on the scheduled `format-markdown-mr` CI job).
- Hardware files: Never edit auto-generated `hardware-configuration.nix` files.
- Portability & Modularity: Avoid hardcoded numeric UIDs/GIDs (prefer dynamic `username` and `users` group). Keep host-specific logic in `hosts/<name>/` and reusable features in `modules/<category>/`.
- Hyprland Lua Conventions: Use standard `function table.name()` syntax instead of anonymous assignments (`table.name = function()`). Keybinding action helpers in `utils.lua` should return callback closures rather than raw command strings.
- Desktop Shell: The environment uses Noctalia; legacy Waybar/sway-specific tools and derivations should be pruned when encountered.
- Sandboxed Execution: Always prioritize sandboxed runners (`safe-python`, `safe-npm`, `safe-npx`) over un-sandboxed equivalents (`python3`, `npm`, `npx`) for tests, one-liners, builds, and package operations to run within Bubblewrap sandboxes.
- Nix Store Access: Never attempt direct filesystem reads, searches, or traversals on `/nix/store` (these are hard-locked and will block execution). Always inspect configuration options, module definitions, and package metadata declaratively via `nix eval` (e.g., `nix eval .#nixosConfigurations.<host>.options.<option>` or `nix eval .#nixosConfigurations.<host>.config.<path>`). Only if declarative evaluation fails or raw source inspection is strictly unavoidable should you trigger a store read request, providing the exact path and rationale.

## Git & Workflow

- Branching: If currently on `main`, automatically create and switch to a new branch for the task without asking for permission. If on another branch, ask the user whether to branch from the current branch or from `main`.

## Provisioning & Installation Scripts (install-nixos, post-install)

- Hands-off by Default: Host onboarding and setup scripts must run unattended/non-interactively by default. Interactive setup steps (e.g. service logins) must be opt-in behind flags (e.g. `--auth`).
- Intent & Prompts: When an explicit setup flag is passed, proceed directly without redundant per-service confirmation prompts (`[Y/n]`), using non-interactive CLI flags where available (e.g., `glab auth login --web`).
- No Redundant PATH Checks: Avoid defensive `command -v` checks in onboarding scripts for tools declaratively managed via NixOS / Home Manager.

## GitLab CI & Scripting Conventions

- Minimal Container Environment (`nixos/nix:latest`): The CI runner image contains only minimal core binaries (`sh`, `git`, `nix`). Common text-processing utilities like `awk` are not pre-installed on `PATH`.
- POSIX Shell Redirection: Avoid piping command output into subshell loops (e.g. `cmd | while read ...; do exit 0; done`) when early termination is required, as `exit` within a pipeline subshell does not terminate the parent script. Use file redirection instead (`cmd > tmp.txt && while read -r line; do ... done < tmp.txt`).
- Declarative JSON Evaluation: In `nixos/nix:latest`, parse JSON files via `nix eval --impure --raw --expr 'let l = (builtins.fromJSON (builtins.readFile ./file.json)); in ...'` rather than relying on external utilities like `jq` on `PATH`.

## Documentation & README Conventions

- Lean READMEs & Developer References: Keep root `README.md` lean and focused on overview and quick navigation. Module-level `README.md` files should focus on immediate directory taxonomy, file maps, key option toggles, and daily quick-reference commands, and may intentionally retain concise developer-reference sections (authoring patterns, quick-reference tables, and local setup commands) — do not strip existing developer-reference sections when auditing READMEs.
- Heavy on Starlight Wiki: Centralize all comprehensive operational documentation, architectural deep-dives, hardware specifications, launch recipes, and multi-step tutorials in-tree under `docs/` (deployed to `nix.kyle-kwong.com`). Every module README must conclude with a direct link to its corresponding Starlight wiki page.
- Synchronization: Whenever adding, modifying, renaming, or removing modules, packages, scripts, CLI flags, options, dotfiles, or CI workflows, keep all affected documentation synchronized before concluding the task:
  - Update **both** the corresponding `docs/<topic>.md` Starlight page and its paired module/directory `README.md` (plus root `README.md`, `docs/index.md`, and `docs/architecture.md` if directory layout, hosts, or `just` commands change).
  - Search all `*.md` files (`grep`) for any removed, renamed, or behavior-changed symbols, packages, scripts, flags, or paths to catch indirect stale references.
  - Verify code examples and Markdown hygiene: ensure CLI flags, Nix snippets (using `_`-prefixed unused args for `deadnix`), Mermaid diagrams, and GFM tables (no unescaped `|` inside table cells) match the actual implementation.

## Antigravity CLI Verification (`home/ai/antigravity.nix`)

- Mandatory Test Suite: Whenever `home/ai/antigravity.nix` is modified, execute the verification suite before marking a task ready for merge:
  1. **Pass (Auto-approved / 0 prompts)**:
     - Nested substitution: `echo $(basename $(dirname $(which git)))`
     - Backtick pipeline substitution: `cat \`which git\` | head -n 1`
     - Arithmetic pipeline substitution: `head -n $((3 + 2)) flake.nix | tail -n 2`
     - Quoted substitution: `echo "Kernel: $(uname -s)" | tr '[:lower:]' '[:upper:]'`
     - Multi-substitution: `echo "$(uname -s) has uptime $(uptime | awk '{print $3}')"`
     - Standard pipeline: `git log -n 5 --oneline | head -n 2`
     - Safe `just` commands: `just --list`, `just eval`, `env -C ~/nix-config just format`, `just -d ~/nix-config -f ~/nix-config/justfile --list`
     - Safe `nix develop` unwrapping (must auto-approve with 0 prompts, even if the current flake has no `devShell`): `nix develop -c echo ok`, `nix develop --command bash -c "meson --version && ninja --version"`, `nix develop -c ./build/test-runner`
  2. **Fail (Auto-denied via denyRules)**:
     - Direct denial: `sudo echo blocked` (must return hook denial)
     - Denied inner substitution: `echo $(sudo echo blocked)` (must return hook denial)
     - Denied pipeline segment: `echo hello | sudo tee /dev/null` (must return hook denial)
     - Denied inner `nix develop` command: `nix develop -c sudo echo blocked`, `nix develop --command bash -c "echo ok && sudo echo blocked"` (must return hook denial)
  3. **Ask (Must prompt / not auto-approved)**:
     - Bare `nix develop` (no `-c` / `--command`), inner redirection (`nix develop --command bash -c "echo hi > /tmp/out"`), and unvetted inner utilities (`nix develop -c curl https://example.com`)
