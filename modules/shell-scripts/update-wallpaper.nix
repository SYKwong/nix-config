{
  pkgs,
  username,
  config_path,
  logHelpers,
  rebuild,
  ...
}:

pkgs.writeShellApplication {
  name = "update-wallpaper";

  runtimeInputs = [
    pkgs.coreutils
    pkgs.git
    pkgs.nix
    pkgs.openssh
    rebuild
  ];

  text = ''
    ${logHelpers}
    if [ "''${EUID}" -eq 0 ]; then
      log_error "Please run update-wallpaper as your regular user (not with sudo)."
      exit 1
    fi

    resolve_wallpaper_dir() {
      if [ -n "''${WALLPAPER_DIR:-}" ]; then
        echo "$WALLPAPER_DIR"
        return 0
      fi

      for candidate_path in \
        "/home/${username}/Projects/private-wallpaper" \
        "/home/${username}/Projects/wallpaper" \
        "/home/${username}/Projects/Wallpaper" \
        "/home/${username}/Projects/wallpapers" \
        "/home/${username}/Projects/Wallpapers" \
        "/home/${username}/Pictures/private-wallpaper" \
        "/home/${username}/Pictures/wallpaper" \
        "/home/${username}/Pictures/Wallpaper" \
        "/home/${username}/Pictures/wallpapers" \
        "/home/${username}/Pictures/Wallpapers" \
        "/home/${username}/Wallpaper" \
        "/home/${username}/wallpaper" \
        "/home/${username}/Wallpapers" \
        "/home/${username}/wallpapers"; do
        if [ -d "$candidate_path/.git" ]; then
          echo "$candidate_path"
          return 0
        fi
      done

      echo "/home/${username}/Projects/private-wallpaper"
    }

    REPO="${config_path}"
    WALLPAPER_DIR=$(resolve_wallpaper_dir)

    # Step 1: Push from the wallpaper repository
    log_info "Step 1/4: Checking wallpaper repository at ''${WALLPAPER_DIR}..."
    if [ ! -d "''${WALLPAPER_DIR}/.git" ]; then
      log_error "Wallpaper repository not found at ''${WALLPAPER_DIR} (no .git directory)."
      exit 1
    fi

    WALLPAPER_BRANCH=$(git -C "$WALLPAPER_DIR" symbolic-ref --quiet --short HEAD || true)
    if [ -n "$WALLPAPER_BRANCH" ]; then
      log_info "Pulling latest changes in wallpaper repository (origin/''${WALLPAPER_BRANCH})..."
      if ! git -C "$WALLPAPER_DIR" pull --rebase --autostash origin "$WALLPAPER_BRANCH"; then
        git -C "$WALLPAPER_DIR" rebase --abort 2>/dev/null || true
        log_error "Failed to pull latest wallpaper repository changes (rebase conflict)."
        exit 1
      fi
    fi

    if [ -n "$(git -C "$WALLPAPER_DIR" status --porcelain)" ]; then
      log_info "Uncommitted changes detected in wallpaper repository; committing..."
      git -C "$WALLPAPER_DIR" add -A
      git -C "$WALLPAPER_DIR" commit -m "feat(wallpaper): update wallpapers $(date +'%Y-%m-%d %H:%M')"
    fi

    log_info "Pushing wallpaper repository to origin..."
    if ! git -C "$WALLPAPER_DIR" push origin HEAD; then
      log_error "Failed to push wallpaper repository to origin."
      exit 1
    fi
    log_success "Wallpaper repository pushed successfully."

    # Step 2: nix flake update wallpapers
    log_info "Step 2/4: Updating wallpapers flake input in ''${REPO}..."
    if [ ! -d "''${REPO}/.git" ]; then
      log_error "Nix configuration repository not found at ''${REPO}."
      exit 1
    fi

    ORIGINAL_BRANCH=$(git -C "$REPO" rev-parse --abbrev-ref HEAD)
    if [ -n "$(git -C "$REPO" status --porcelain)" ]; then
      log_error "nix-config has uncommitted changes. Please commit, stash, or discard them first."
      exit 1
    fi

    TIMESTAMP=$(date +'%Y%m%d-%H%M%S')
    UPDATE_BRANCH="wallpaper-update-''${TIMESTAMP}"

    if [ "$ORIGINAL_BRANCH" = "main" ]; then
      log_info "Fast-forwarding local main branch from origin..."
      git -C "$REPO" pull --ff-only origin main || log_warn "Could not fast-forward main; continuing on current commit."
      log_info "Creating dedicated update branch ''${UPDATE_BRANCH}..."
      git -C "$REPO" checkout -b "$UPDATE_BRANCH"
    else
      log_info "Currently on feature branch ''${ORIGINAL_BRANCH}; fetching latest origin/main..."
      git -C "$REPO" fetch origin main || log_warn "Could not fetch origin/main; branching from local origin/main."
      log_info "Creating dedicated update branch ''${UPDATE_BRANCH} from origin/main..."
      git -C "$REPO" checkout -b "$UPDATE_BRANCH" origin/main
    fi

    log_info "Running 'nix flake update wallpapers'..."
    if ! (cd "$REPO" && nix flake update wallpapers); then
      log_error "Failed to update wallpapers input."
      git -C "$REPO" checkout "$ORIGINAL_BRANCH"
      git -C "$REPO" branch -D "$UPDATE_BRANCH" 2>/dev/null || true
      exit 1
    fi

    if [ -z "$(git -C "$REPO" status --porcelain flake.lock)" ]; then
      log_info "flake.lock is already up to date with the latest wallpapers."
      git -C "$REPO" checkout "$ORIGINAL_BRANCH"
      git -C "$REPO" branch -D "$UPDATE_BRANCH" 2>/dev/null || true
      exit 0
    fi
    log_success "flake.lock successfully updated with new wallpaper revision."

    # Step 3: nrs (rebuild)
    log_info "Step 3/4: Rebuilding system live (rebuild / nrs)..."
    if ! rebuild; then
      log_error "System rebuild failed. Restoring repository state..."
      git -C "$REPO" checkout "$ORIGINAL_BRANCH"
      git -C "$REPO" branch -D "$UPDATE_BRANCH" 2>/dev/null || true
      exit 1
    fi
    log_success "System rebuilt and switched live."

    wait_for_auto_merge() {
      local repo_dir="$1"
      local update_branch="$2"
      local pre_merge_main_sha="$3"
      local max_wait_seconds=60
      local poll_interval_seconds=3
      local elapsed=0

      log_info "Waiting for GitLab auto-merge to land on origin/main (up to ''${max_wait_seconds}s)..."
      while [ "$elapsed" -lt "$max_wait_seconds" ]; do
        sleep "$poll_interval_seconds"
        elapsed=$((elapsed + poll_interval_seconds))

        local remote_refs
        if ! remote_refs=$(git -C "$repo_dir" ls-remote --heads origin main "$update_branch" 2>/dev/null); then
          continue
        fi

        local remote_main_sha=""
        local remote_update_sha=""
        local ref_sha
        local ref_name
        while IFS=$'\t' read -r ref_sha ref_name; do
          case "$ref_name" in
            "refs/heads/main") remote_main_sha="$ref_sha" ;;
            "refs/heads/''${update_branch}") remote_update_sha="$ref_sha" ;;
          esac
        done <<< "$remote_refs"

        if [ -z "$remote_update_sha" ]; then
          if [ -n "$remote_main_sha" ] && [ "$remote_main_sha" != "$pre_merge_main_sha" ]; then
            return 0
          fi
          log_warn "Remote branch ''${update_branch} disappeared without advancing origin/main."
          return 1
        fi
      done

      log_warn "Timed out waiting for GitLab auto-merge after ''${max_wait_seconds}s."
      return 1
    }

    sync_merged_main() {
      local repo_dir="$1"
      local original_branch="$2"
      local update_branch="$3"
      local pre_merge_main_sha="$4"

      if ! wait_for_auto_merge "$repo_dir" "$update_branch" "$pre_merge_main_sha"; then
        log_warn "Run 'git pull' on main once the merge request finishes merging."
        return 1
      fi

      if [ "$original_branch" = "main" ]; then
        log_info "Fast-forwarding local main from origin..."
        if ! git -C "$repo_dir" -c core.hooksPath=/dev/null -c core.fsmonitor=false pull --ff-only origin main; then
          log_warn "Could not fast-forward local main; run 'git pull' manually."
          return 1
        fi
      else
        log_info "Updating local main ref from origin/main..."
        if ! git -C "$repo_dir" fetch origin main; then
          log_warn "Could not fetch origin/main; run 'git fetch origin main' manually."
          return 1
        fi
        if git -C "$repo_dir" merge-base --is-ancestor refs/heads/main refs/remotes/origin/main 2>/dev/null; then
          local target_main_sha
          target_main_sha=$(git -C "$repo_dir" rev-parse refs/remotes/origin/main)
          if ! git -C "$repo_dir" update-ref refs/heads/main "$target_main_sha"; then
            log_warn "Could not update local main ref."
            return 1
          fi
        else
          log_warn "Local main has diverged from origin/main; skipping fast-forward update."
          return 1
        fi
      fi

      git -C "$repo_dir" branch -D "$update_branch" >/dev/null 2>&1 || true
      git -C "$repo_dir" update-ref -d "refs/remotes/origin/''${update_branch}" >/dev/null 2>&1 || true
      "/etc/profiles/per-user/${username}/bin/noctalia" msg plugin local/git_sync:git_sync all refresh >/dev/null 2>&1 || true
      log_success "Local main fast-forwarded and temporary branch ''${update_branch} cleaned up."
      return 0
    }

    # Step 4: commit, push, and automerge
    log_info "Step 4/4: Committing, pushing, and creating auto-merge request..."
    (cd "$REPO" && nix fmt)

    COMMIT_MSG="chore(flake): update wallpapers $(date +'%Y-%m-%d')"
    git -C "$REPO" add flake.lock
    git -C "$REPO" commit -m "$COMMIT_MSG"

    PRE_MERGE_MAIN_SHA=$(git -C "$REPO" ls-remote --heads origin main 2>/dev/null | cut -f1 || true)

    log_info "Pushing update branch with GitLab push options for auto-merge..."
    if ! git -C "$REPO" push -u origin "$UPDATE_BRANCH" \
      -o merge_request.create \
      -o merge_request.target=main \
      -o merge_request.title="$COMMIT_MSG" \
      -o merge_request.description="Automated wallpaper update via update-wallpaper script." \
      -o merge_request.auto_merge \
      -o merge_request.remove_source_branch \
      -o merge_request.squash; then
      log_error "Failed to push update branch to origin."
      exit 1
    fi
    log_success "Pushed with GitLab push options (auto-merge requested)."

    log_info "Returning repository to ''${ORIGINAL_BRANCH}..."
    git -C "$REPO" checkout "$ORIGINAL_BRANCH"

    MAIN_SYNCED=false
    if sync_merged_main "$REPO" "$ORIGINAL_BRANCH" "$UPDATE_BRANCH" "$PRE_MERGE_MAIN_SHA"; then
      MAIN_SYNCED=true
    fi

    echo ""
    log_success "Wallpaper update pipeline finished successfully!"
    printf "    %b1. Wallpaper repository pushed%b\n" "$BOLD" "$RESET"
    printf "    %b2. flake.lock updated%b\n" "$BOLD" "$RESET"
    printf "    %b3. NixOS live switch completed%b\n" "$BOLD" "$RESET"
    printf "    %b4. MR submitted with auto-merge enabled%b\n" "$BOLD" "$RESET"
    if [ "$MAIN_SYNCED" = true ]; then
      printf "    %b5. Local main fast-forwarded and temporary branch cleaned up%b\n" "$BOLD" "$RESET"
    else
      printf "    %b5. Auto-merge pending (run 'git pull' on main once merged)%b\n" "$BOLD" "$RESET"
    fi
  '';
}
