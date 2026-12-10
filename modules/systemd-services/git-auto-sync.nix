{
  config,
  lib,
  pkgs,
  ...
}:

let
  repositories = {
    private-wallpaper = {
      path = "~/Projects/private-wallpaper";
      commitScope = "wallpaper";
      commitMessage = "update wallpapers";
    };

    dev-notes = {
      path = "~/Projects/dev-notes";
      commitScope = "notes";
      commitMessage = "automated update";
    };

    flake-templates = {
      path = "~/Projects/flake-templates";
      pullOnly = true;
    };

    homelab-docs = {
      path = "~/Projects/homelab-docs";
      pullOnly = true;
    };

    nix-docs = {
      path = "~/Projects/nix-docs";
      pullOnly = true;
    };
  };

  cfg = config.custom.systemd-services.git-auto-sync;

  enabledRepositories = lib.filterAttrs (_: repository: repository.enable) cfg.repositories;

  repositoriesJson = pkgs.writeText "git-auto-sync-repositories.json" (
    builtins.toJSON (
      lib.mapAttrs (_: repository: {
        inherit (repository)
          path
          remote
          commitScope
          commitMessage
          pullOnly
          ;
      }) enabledRepositories
    )
  );

  repositorySubmodule = lib.types.submodule (
    { name, ... }:
    {
      options = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Whether to enable scheduled Git synchronization for this repository.";
        };

        path = lib.mkOption {
          type = lib.types.str;
          description = "Local filesystem path to the Git repository (supports leading ~/ expanded to $HOME).";
        };

        remote = lib.mkOption {
          type = lib.types.str;
          default = "origin";
          description = "Git remote name to synchronize with.";
        };

        commitScope = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "Conventional Commit scope used in automated sync commit messages.";
        };

        commitMessage = lib.mkOption {
          type = lib.types.str;
          default = "automated sync";
          description = "Commit description formatted as `sync(<commitScope>): <commitMessage> <timestamp>`.";
        };

        pullOnly = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "When true, only fast-forward pull from the remote without staging, committing, or pushing local changes.";
        };

        onCalendar = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Optional systemd OnCalendar override for this repository's timer.";
        };

        randomizedDelaySec = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Optional systemd RandomizedDelaySec override for this repository's timer.";
        };
      };
    }
  );

  gitAutoSync = pkgs.writeShellApplication {
    name = "git-auto-sync";

    runtimeInputs = with pkgs; [
      coreutils
      git
      jq
      openssh
      util-linux
    ];

    text = ''
      config_file="''${GIT_AUTO_SYNC_CONFIG:-${repositoriesJson}}"

      print_usage() {
        cat <<'EOF'
      Usage: git-auto-sync [OPTIONS] [REPOSITORY...]

      Pull (--rebase --autostash), auto-commit dirty changes, and push configured Git repositories.

      Options:
        -p, --pull-only   Only fast-forward pull from the remote; never stage, commit, or push
        -l, --list        List configured enabled repositories and exit
        -h, --help        Show this help message and exit
      EOF
      }

      expand_repository_path() {
        local raw_path="$1"
        local tilde="~"
        case "$raw_path" in
          "$tilde") printf '%s\n' "$HOME" ;;
          "$tilde/"*) printf '%s/%s\n' "$HOME" "''${raw_path:2}" ;;
          *) printf '%s\n' "$raw_path" ;;
        esac
      }

      list_repositories() {
        local repository_name
        local raw_path
        local mode
        local expanded_path

        while IFS=$'\t' read -r repository_name raw_path mode; do
          [ -n "$repository_name" ] || continue
          expanded_path=$(expand_repository_path "$raw_path")
          printf '%s\t%s\t%s\n' "$repository_name" "$expanded_path" "$mode"
        done < <(
          jq -r 'to_entries[] | "\(.key)\t\(.value.path)\t\(if (.value.pullOnly // false) then "pull-only" else "sync" end)"' "$config_file"
        )
      }

      has_in_progress_git_operation() {
        local git_directory="$1"
        local sentinel_path

        for sentinel_path in \
          rebase-merge \
          rebase-apply \
          MERGE_HEAD \
          CHERRY_PICK_HEAD \
          REVERT_HEAD \
          BISECT_LOG; do
          if [ -e "''${git_directory}/''${sentinel_path}" ]; then
            return 0
          fi
        done

        return 1
      }

      wait_for_git_index_lock() {
        local index_lock_path="$1"
        local attempt=0

        while [ -e "$index_lock_path" ]; do
          attempt=$((attempt + 1))
          if [ "$attempt" -gt 10 ]; then
            return 1
          fi
          sleep 0.5
        done

        return 0
      }

      has_unpushed_commits() {
        local remote_name="$1"
        local current_branch="$2"
        local remote_branch_ref="$3"

        if ! git rev-parse --verify HEAD >/dev/null 2>&1; then
          return 1
        fi

        if [ -z "$remote_branch_ref" ]; then
          return 0
        fi

        local remote_tracking_ref="refs/remotes/''${remote_name}/''${current_branch}"
        if git show-ref --verify --quiet "$remote_tracking_ref"; then
          local ahead_count
          ahead_count=$(git rev-list --count "''${remote_tracking_ref}..HEAD")
          [ "$ahead_count" -gt 0 ]
          return
        fi

        local local_head
        local remote_head
        local_head=$(git rev-parse HEAD)
        remote_head=$(printf '%s\n' "$remote_branch_ref" | cut -f1)
        [ "$local_head" != "$remote_head" ]
      }

      pull_fast_forward_only() {
        local repository_name="$1"
        local remote_name="$2"
        local current_branch="$3"
        local remote_branch_ref="$4"

        if [ -z "$remote_branch_ref" ]; then
          echo "[git-auto-sync] ''${repository_name}: remote branch ''${remote_name}/''${current_branch} does not exist; skipping (pull-only)."
          return 0
        fi

        local head_before
        head_before=$(git rev-parse HEAD 2>/dev/null || true)

        if ! git pull --no-rebase --ff-only --no-autostash "$remote_name" "$current_branch"; then
          echo "[git-auto-sync] ''${repository_name}: fast-forward pull failed (diverged history or conflicting local changes)." >&2
          return 1
        fi

        local head_after
        head_after=$(git rev-parse HEAD 2>/dev/null || true)
        if [ "$head_before" = "$head_after" ]; then
          echo "[git-auto-sync] ''${repository_name}: up to date (pull-only)."
        else
          local short_head
          short_head=$(git rev-parse --short HEAD)
          echo "[git-auto-sync] ''${repository_name}: fast-forwarded to ''${short_head} (pull-only)."
        fi
      }

      sync_repository() {
        local repository_name="$1"
        local force_pull_only="$2"
        local -a repo_fields=()

        if ! jq -e --arg name "$repository_name" 'has($name)' "$config_file" >/dev/null 2>&1; then
          echo "[git-auto-sync] Unknown or disabled repository: ''${repository_name}" >&2
          return 1
        fi

        mapfile -t repo_fields < <(
          jq -r --arg name "$repository_name" '.[$name] | (.path, .remote, .commitScope, (.commitMessage // "automated sync"), (.pullOnly // false))' "$config_file"
        )

        local raw_path="''${repo_fields[0]}"
        local remote_name="''${repo_fields[1]}"
        local commit_scope="''${repo_fields[2]}"
        local commit_message="''${repo_fields[3]}"
        local repo_pull_only="''${repo_fields[4]}"

        local is_pull_only=false
        if [ "$force_pull_only" = "true" ] || [ "$repo_pull_only" = "true" ]; then
          is_pull_only=true
        fi

        local repository_path
        repository_path=$(expand_repository_path "$raw_path")

        if [ ! -e "''${repository_path}/.git" ]; then
          echo "[git-auto-sync] ''${repository_name}: repository not found at ''${repository_path}; skipping."
          return 0
        fi

        local lock_file
        lock_file="''${XDG_RUNTIME_DIR:-/tmp}/git-auto-sync-$(id -u)-''${repository_name}.lock"

        (
          exec 9>"$lock_file"
          if ! flock -n 9; then
            echo "[git-auto-sync] ''${repository_name}: another sync is already running; skipping."
            exit 0
          fi

          cd "$repository_path" || exit 1

          local git_directory
          if ! git_directory=$(git rev-parse --git-dir 2>/dev/null); then
            echo "[git-auto-sync] ''${repository_name}: failed to resolve git directory; skipping." >&2
            exit 1
          fi

          if has_in_progress_git_operation "$git_directory"; then
            echo "[git-auto-sync] ''${repository_name}: Git operation already in progress; skipping."
            exit 0
          fi

          local current_branch
          current_branch=$(git symbolic-ref --quiet --short HEAD || true)
          if [ -z "$current_branch" ]; then
            echo "[git-auto-sync] ''${repository_name}: detached HEAD; skipping."
            exit 0
          fi

          if ! wait_for_git_index_lock "''${git_directory}/index.lock"; then
            echo "[git-auto-sync] ''${repository_name}: index.lock still present after waiting; skipping."
            exit 0
          fi

          export SSH_AUTH_SOCK="''${SSH_AUTH_SOCK:-/run/user/$(id -u)/gcr/ssh}"
          export GIT_SSH_COMMAND="''${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=5}"
          export GIT_TERMINAL_PROMPT=0

          local remote_branch_ref
          if ! remote_branch_ref=$(git ls-remote --heads "$remote_name" "$current_branch" 2>/dev/null); then
            echo "[git-auto-sync] ''${repository_name}: remote ''${remote_name} unreachable or SSH key not loaded; skipping."
            exit 0
          fi

          if [ "$is_pull_only" = "true" ]; then
            if ! pull_fast_forward_only "$repository_name" "$remote_name" "$current_branch" "$remote_branch_ref"; then
              exit 1
            fi
            exit 0
          fi

          if [ -n "$remote_branch_ref" ] && git rev-parse --verify HEAD >/dev/null 2>&1; then
            if ! git pull --rebase --autostash "$remote_name" "$current_branch"; then
              git rebase --abort 2>/dev/null || true
              echo "[git-auto-sync] ''${repository_name}: git pull --rebase failed; aborted rebase." >&2
              exit 1
            fi
          fi

          local commit_timestamp
          local full_commit_message
          if [ -n "$(git status --porcelain)" ]; then
            if ! git add -A; then
              echo "[git-auto-sync] ''${repository_name}: git add failed." >&2
              exit 1
            fi

            if ! git diff --cached --quiet; then
              commit_timestamp=$(date +'%Y-%m-%d %H:%M')
              if [ -n "$commit_message" ]; then
                full_commit_message="sync(''${commit_scope}): ''${commit_message} ''${commit_timestamp}"
              else
                full_commit_message="sync(''${commit_scope}): ''${commit_timestamp}"
              fi
              if ! git commit -m "$full_commit_message"; then
                echo "[git-auto-sync] ''${repository_name}: git commit failed." >&2
                exit 1
              fi
            fi
          fi

          if has_unpushed_commits "$remote_name" "$current_branch" "$remote_branch_ref"; then
            if ! git push "$remote_name" "$current_branch"; then
              echo "[git-auto-sync] ''${repository_name}: git push failed; local commits remain for next sync." >&2
              exit 1
            fi
            echo "[git-auto-sync] ''${repository_name}: synchronized and pushed."
          else
            echo "[git-auto-sync] ''${repository_name}: up to date."
          fi
        )
      }

      force_pull_only=false
      declare -a target_repositories=()

      while [ "$#" -gt 0 ]; do
        case "$1" in
          -h | --help)
            print_usage
            exit 0
            ;;
          -l | --list)
            list_repositories
            exit 0
            ;;
          -p | --pull-only)
            force_pull_only=true
            shift
            ;;
          --)
            shift
            while [ "$#" -gt 0 ]; do
              target_repositories+=("$1")
              shift
            done
            ;;
          -*)
            echo "Unknown option: $1" >&2
            print_usage >&2
            exit 1
            ;;
          *)
            target_repositories+=("$1")
            shift
            ;;
        esac
      done

      if [ "''${#target_repositories[@]}" -eq 0 ]; then
        mapfile -t target_repositories < <(jq -r 'keys[]' "$config_file")
      fi

      if [ "''${#target_repositories[@]}" -eq 0 ]; then
        exit 0
      fi

      exit_status=0
      for repository_name in "''${target_repositories[@]}"; do
        if ! sync_repository "$repository_name" "$force_pull_only"; then
          exit_status=1
        fi
      done

      exit "$exit_status"
    '';
  };
in
{
  options.custom.systemd-services.git-auto-sync = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to enable scheduled Git auto-commit and sync user services and timers.";
    };

    onCalendar = lib.mkOption {
      type = lib.types.str;
      default = "daily";
      description = "Default systemd OnCalendar schedule for repository synchronization timers.";
    };

    randomizedDelaySec = lib.mkOption {
      type = lib.types.str;
      default = "15m";
      description = "Default systemd RandomizedDelaySec for repository synchronization timers.";
    };

    repositories = lib.mkOption {
      type = lib.types.attrsOf repositorySubmodule;
      default = { };
      description = "Declarative map of Git repositories to synchronize on a schedule.";
    };
  };

  config = lib.mkMerge [
    {
      custom.systemd-services.git-auto-sync.repositories = lib.mapAttrs (
        _: lib.mapAttrs (_: lib.mkDefault)
      ) repositories;
    }

    (lib.mkIf cfg.enable {
      assertions = lib.mapAttrsToList (name: _: {
        assertion = builtins.match "[a-zA-Z0-9._-]+" name != null;
        message = "custom.systemd-services.git-auto-sync.repositories.${name}: repository name must match [a-zA-Z0-9._-]+ for systemd unit naming.";
      }) enabledRepositories;

      environment.systemPackages = [
        gitAutoSync
      ];

      systemd.user.services = lib.mapAttrs' (
        name: repository:
        lib.nameValuePair "git-auto-sync-${name}" {
          description = "Synchronize ${name} Git repository (${repository.path})";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${gitAutoSync}/bin/git-auto-sync ${lib.optionalString repository.pullOnly "--pull-only "}${lib.escapeShellArg name}";
            Nice = 19;
            CPUSchedulingPolicy = "idle";
            IOSchedulingClass = "idle";
            Environment = [
              "SSH_AUTH_SOCK=%t/gcr/ssh"
            ];
          };
        }
      ) enabledRepositories;

      systemd.user.timers = lib.mapAttrs' (
        name: repository:
        lib.nameValuePair "git-auto-sync-${name}" {
          description = "Scheduled synchronization of ${name} Git repository";
          timerConfig = {
            OnCalendar = if repository.onCalendar != null then repository.onCalendar else cfg.onCalendar;
            Persistent = true;
            RandomizedDelaySec =
              if repository.randomizedDelaySec != null then
                repository.randomizedDelaySec
              else
                cfg.randomizedDelaySec;
          };
          wantedBy = [ "timers.target" ];
        }
      ) enabledRepositories;
    })
  ];
}
