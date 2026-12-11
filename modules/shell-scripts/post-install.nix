{
  pkgs,
  hostname,
  config_path,
  ...
}:

pkgs.writeShellApplication {
  name = "post-install";

  runtimeInputs = with pkgs; [
    atuin
    coreutils
    cryptsetup
    gawk
    gh
    git
    glab
    gnugrep
    jq
    nix
    openssh
    systemd
  ];

  text = ''
    find_repo_dir() {
      if [ -n "''${NIX_CONFIG_DIR:-}" ] && [ -f "''${NIX_CONFIG_DIR}/flake.nix" ]; then
        echo "$NIX_CONFIG_DIR"
        return 0
      fi

      if git_root=$(git rev-parse --show-toplevel 2>/dev/null); then
        if [ -f "$git_root/flake.nix" ] && [ -d "$git_root/secrets" ]; then
          echo "$git_root"
          return 0
        fi
      fi

      local cur="$PWD"
      while [ "$cur" != "/" ]; do
        if [ -f "$cur/flake.nix" ] && [ -d "$cur/secrets" ]; then
          echo "$cur"
          return 0
        fi
        cur=$(dirname "$cur")
      done

      for candidate in \
        "${config_path}" \
        "''${HOME:-}/nix-config" \
        "/etc/nixos"; do
        if [ -f "$candidate/flake.nix" ] && [ -d "$candidate/secrets" ]; then
          echo "$candidate"
          return 0
        fi
      done

      return 1
    }

    if ! REPO_DIR=$(find_repo_dir); then
      echo "Error: Cannot locate nix-config repository." >&2
      echo "Please run from within the repository or set NIX_CONFIG_DIR." >&2
      exit 1
    fi

    KEYS_FILE="$REPO_DIR/secrets/keys.nix"
    HOST_IDENTIFIER=""
    HOST_ECDSA_KEY=""
    HOST_ED25519_KEY=""
    USER_ECDSA_KEY=""
    USER_ED25519_KEY=""
    WITH_AUTH=false
    AUTH_ONLY=false
    KEY_PASSPHRASE=""
    PASSPHRASE_PROVIDED=false
    PASSPHRASE_FILE=""

    if [ -n "''${SSH_PASSPHRASE:-}" ]; then
      KEY_PASSPHRASE="$SSH_PASSPHRASE"
      PASSPHRASE_PROVIDED=true
    fi

    print_usage() {
      cat <<'EOF'
    Usage: post-install [OPTIONS]

    Options:
      --auth, -a, auth              Run full post-install setup and authenticate services
      --auth-only, -A, auth-only    Run only service authentication (Atuin, GitHub, GitLab, NordVPN)
      --passphrase, -p <value>      Passphrase for newly generated user SSH keys
      --passphrase-file <path|->    Read user SSH key passphrase from file (or '-' for stdin)
      --help, -h                    Show this help message

    Environment:
      SSH_PASSPHRASE                Passphrase for newly generated user SSH keys (prefer over --passphrase)
      NIX_CONFIG_DIR                Override path to the nix-config repository
    EOF
    }

    while [ "$#" -gt 0 ]; do
      case "$1" in
        --auth-only | -A | auth-only)
          AUTH_ONLY=true
          WITH_AUTH=true
          shift
          ;;
        --auth | -a | auth)
          WITH_AUTH=true
          shift
          ;;
        --passphrase | -p)
          if [ "$#" -lt 2 ]; then
            echo "Error: $1 requires a passphrase argument." >&2
            exit 1
          fi
          KEY_PASSPHRASE="$2"
          PASSPHRASE_PROVIDED=true
          shift 2
          ;;
        --passphrase=*)
          KEY_PASSPHRASE="''${1#*=}"
          PASSPHRASE_PROVIDED=true
          shift
          ;;
        --passphrase-file)
          if [ "$#" -lt 2 ]; then
            echo "Error: $1 requires a file path (or '-' for stdin)." >&2
            exit 1
          fi
          PASSPHRASE_FILE="$2"
          shift 2
          ;;
        --passphrase-file=*)
          PASSPHRASE_FILE="''${1#*=}"
          shift
          ;;
        --help | -h)
          print_usage
          exit 0
          ;;
        *)
          echo "Error: Unknown option '$1'." >&2
          print_usage >&2
          exit 1
          ;;
      esac
    done

    if [ -n "$PASSPHRASE_FILE" ]; then
      if [ "$PASSPHRASE_FILE" = "-" ]; then
        IFS= read -r KEY_PASSPHRASE || true
      else
        if [ ! -r "$PASSPHRASE_FILE" ]; then
          echo "Error: Cannot read passphrase file '$PASSPHRASE_FILE'." >&2
          exit 1
        fi
        IFS= read -r KEY_PASSPHRASE <"$PASSPHRASE_FILE" || true
      fi
      KEY_PASSPHRASE="''${KEY_PASSPHRASE%$'\r'}"
      PASSPHRASE_PROVIDED=true
    fi

    if [ "$PASSPHRASE_PROVIDED" = true ] && [ -z "$KEY_PASSPHRASE" ]; then
      echo "Error: SSH key passphrase cannot be empty." >&2
      exit 1
    fi

    determine_host_identifier() {
      if [ -f /etc/hostname ]; then
        HOST_IDENTIFIER=$(tr -d '[:space:]' </etc/hostname)
      else
        HOST_IDENTIFIER="${hostname}"
      fi

      if [ -z "$HOST_IDENTIFIER" ]; then
        HOST_IDENTIFIER="${hostname}"
      fi
      echo "Setting up SSH keys for host: $HOST_IDENTIFIER"
    }

    enroll_tpm2_luks() {
      local luks_device="/dev/disk/by-partlabel/disk-main-luks"

      if [ ! -b "$luks_device" ]; then
        return 0
      fi

      if [ ! -e /dev/tpmrm0 ] && [ ! -e /dev/tpm0 ]; then
        echo "Notice: LUKS volume found at $luks_device, but no TPM2 device detected. Skipping TPM2 enrollment."
        return 0
      fi

      if sudo cryptsetup luksDump "$luks_device" 2>/dev/null | grep -q "systemd-tpm2"; then
        echo "TPM2 is already enrolled for $luks_device. Skipping..."
        return 0
      fi

      if ! bootctl status --no-pager 2>/dev/null | grep -q "Secure Boot: enabled"; then
        echo "Warning: Secure Boot is not active. Sealing against PCR 7 requires Secure Boot enabled in BIOS."
      fi

      echo ""
      echo "LUKS partition detected at $luks_device."
      echo "Enrolling TPM2 for automatic unlocking (PCR 7)..."
      sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 "$luks_device"
    }

    ensure_git_ssh_remote() {
      local remote_url
      remote_url=$(git -C "$REPO_DIR" remote get-url origin 2>/dev/null || true)

      if [[ $remote_url =~ ^https://([^/]+)/(.+)$ ]]; then
        local host="''${BASH_REMATCH[1]}"
        local repo_path="''${BASH_REMATCH[2]}"
        local ssh_url="git@''${host}:''${repo_path}"
        echo "Updating git remote origin from HTTPS to SSH ($ssh_url)..."
        git -C "$REPO_DIR" remote set-url origin "$ssh_url"
      fi
    }

    seed_dolphin_state() {
      local target_file="''${HOME}/.local/state/dolphinstaterc"
      local template_file="$REPO_DIR/config/kde/dolphin/dolphinstaterc"

      if [ ! -f "$template_file" ] || [ -f "$target_file" ]; then
        return 0
      fi

      mkdir -p "''${HOME}/.local/state"
      rm -f "$target_file"
      cp "$template_file" "$target_file"
    }

    ensure_host_ssh_keys() {
      local host_ecdsa_key_path="/etc/ssh/ssh_host_ecdsa_key"
      local host_ecdsa_pub_file="''${host_ecdsa_key_path}.pub"
      if [ ! -f "$host_ecdsa_pub_file" ]; then
        echo "Host ECDSA P-384 SSH key not found. Generating $host_ecdsa_key_path..."
        sudo ssh-keygen -t ecdsa -b 384 -N "" -f "$host_ecdsa_key_path"
      fi
      HOST_ECDSA_KEY=$(awk '{print $1 " " $2}' "$host_ecdsa_pub_file")
      if [[ "$HOST_ECDSA_KEY" != ecdsa-sha2-nistp384\ * ]]; then
        echo "==> [WARN] Existing $host_ecdsa_pub_file is not ecdsa-sha2-nistp384; consider regenerating with -b 384." >&2
      fi
      echo "Host ECDSA P-384 public key: $HOST_ECDSA_KEY"

      local host_ed25519_key_path="/etc/ssh/ssh_host_ed25519_key"
      local host_ed25519_pub_file="''${host_ed25519_key_path}.pub"
      if [ ! -f "$host_ed25519_pub_file" ]; then
        echo "Legacy host Ed25519 SSH key (for agenix) not found. Generating $host_ed25519_key_path..."
        sudo ssh-keygen -t ed25519 -N "" -f "$host_ed25519_key_path"
      fi
      HOST_ED25519_KEY=$(awk '{print $1 " " $2}' "$host_ed25519_pub_file")
      echo "Host Ed25519 public key (legacy/agenix): $HOST_ED25519_KEY"
    }

    resolve_ssh_passphrase() {
      if [ "$PASSPHRASE_PROVIDED" = true ]; then
        return 0
      fi

      if [ ! -t 0 ]; then
        echo "Error: SSH key passphrase is required when generating new user keys in non-interactive mode." >&2
        echo "Provide --passphrase <passphrase>, --passphrase-file <path|->, or set SSH_PASSPHRASE." >&2
        exit 1
      fi

      local first_passphrase=""
      local confirm_passphrase=""
      while true; do
        read -r -s -p "Enter passphrase for new user SSH keys: " first_passphrase
        echo ""
        if [ -z "$first_passphrase" ]; then
          echo "Passphrase cannot be empty. Please try again." >&2
          continue
        fi

        read -r -s -p "Confirm passphrase: " confirm_passphrase
        echo ""
        if [ "$first_passphrase" != "$confirm_passphrase" ]; then
          echo "Passphrases do not match. Please try again." >&2
          continue
        fi

        KEY_PASSPHRASE="$first_passphrase"
        PASSPHRASE_PROVIDED=true
        break
      done
    }

    ensure_user_ssh_keys() {
      local user_ecdsa_key_path="''${HOME}/.ssh/id_ecdsa"
      local user_ecdsa_pub_file="''${user_ecdsa_key_path}.pub"
      if [ ! -f "$user_ecdsa_pub_file" ]; then
        if [ -f "$user_ecdsa_key_path" ]; then
          echo "Error: Private key $user_ecdsa_key_path exists without $user_ecdsa_pub_file; refusing to overwrite." >&2
          exit 1
        fi
        resolve_ssh_passphrase
        echo "User ECDSA P-384 SSH key not found. Generating $user_ecdsa_key_path..."
        mkdir -p "''${HOME}/.ssh"
        chmod 700 "''${HOME}/.ssh"
        ssh-keygen -t ecdsa -b 384 -a 100 -N "$KEY_PASSPHRASE" -f "$user_ecdsa_key_path"
      fi
      USER_ECDSA_KEY=$(awk '{print $1 " " $2}' "$user_ecdsa_pub_file")
      if [[ "$USER_ECDSA_KEY" != ecdsa-sha2-nistp384\ * ]]; then
        echo "==> [WARN] Existing $user_ecdsa_pub_file is not ecdsa-sha2-nistp384; consider regenerating with -b 384." >&2
      fi
      echo "User ECDSA P-384 public key: $USER_ECDSA_KEY"

      local user_ed25519_key_path="''${HOME}/.ssh/id_ed25519"
      local user_ed25519_pub_file="''${user_ed25519_key_path}.pub"
      if [ ! -f "$user_ed25519_pub_file" ]; then
        if [ -f "$user_ed25519_key_path" ]; then
          echo "Error: Private key $user_ed25519_key_path exists without $user_ed25519_pub_file; refusing to overwrite." >&2
          exit 1
        fi
        resolve_ssh_passphrase
        echo "Legacy user Ed25519 SSH key (for agenix) not found. Generating $user_ed25519_key_path..."
        mkdir -p "''${HOME}/.ssh"
        chmod 700 "''${HOME}/.ssh"
        ssh-keygen -t ed25519 -a 100 -N "$KEY_PASSPHRASE" -f "$user_ed25519_key_path"
      fi
      USER_ED25519_KEY=$(awk '{print $1 " " $2}' "$user_ed25519_pub_file")
      echo "User Ed25519 public key (legacy/agenix): $USER_ED25519_KEY"
    }

    key_exists_in_section() {
      local parent="$1"
      local attr="$2"
      local exists
      exists=$(
        nix eval --raw --file "$KEYS_FILE" \
          --apply "k: let section = if \"''${parent}\" == \"\" then (k.\"''${attr}\" or { }) else ((k.\"''${parent}\" or { }).\"''${attr}\" or { }); in if section ? \"''${HOST_IDENTIFIER}\" then \"yes\" else \"no\""
      )
      [ "$exists" = "yes" ]
    }

    insert_key_in_section() {
      local parent="$1"
      local attr="$2"
      local pubkey="$3"

      if ! awk -v parent="$parent" -v attr="$attr" -v name="$HOST_IDENTIFIER" -v key="$pubkey" '
        BEGIN {
          depth = 0
          target_depth = (parent == "" ? 1 : 2)
          in_parent = (parent == "" ? 1 : 0)
          in_target = 0
          inserted = 0
        }
        {
          clean = $0
          gsub(/"([^"\\]|\\.)*"/, "\"\"", clean)
          sub(/#.*/, "", clean)

          opens = gsub(/\{/, "{", clean)
          closes = gsub(/\}/, "}", clean)
          new_depth = depth + opens - closes

          if (in_target && new_depth <= target_depth) {
            entry_indent = (parent == "" ? "    " : "      ")
            print entry_indent "\"" name "\" = \"" key "\";"
            in_target = 0
            inserted = 1
            print $0
            depth = new_depth
            if (parent != "" && depth < 2) {
              in_parent = 0
            }
            next
          }

          if (!in_target && !inserted) {
            if (parent != "" && !in_parent && depth == 1 && $0 ~ "^[[:space:]]*" parent "[[:space:]]*=[[:space:]]*\\{") {
              in_parent = 1
            } else if (in_parent && depth == target_depth && $0 ~ "^[[:space:]]*" attr "[[:space:]]*=[[:space:]]*\\{") {
              if (opens == closes && opens >= 1) {
                match($0, /^[[:space:]]*/)
                ind = substr($0, 1, RLENGTH)
                print ind attr " = {"
                print ind "  \"" name "\" = \"" key "\";"
                print ind "};"
                inserted = 1
                depth = new_depth
                next
              }
              in_target = 1
            }
          }

          print $0
          depth = new_depth
          if (parent != "" && depth < 2) {
            in_parent = 0
          }
        }
        END {
          if (!inserted) {
            exit 1
          }
        }
      ' "$KEYS_FILE" >"''${KEYS_FILE}.tmp"; then
        rm -f "''${KEYS_FILE}.tmp"
        local section_label="''${parent:+''${parent}.}''${attr}"
        echo "Error: Could not find section '$section_label' in $KEYS_FILE." >&2
        exit 1
      fi

      mv "''${KEYS_FILE}.tmp" "$KEYS_FILE"
    }

    update_keys_nix() {
      local updated=false

      if ! key_exists_in_section "" "users"; then
        echo "Adding '$HOST_IDENTIFIER' ECDSA P-384 user key to users in $KEYS_FILE..."
        insert_key_in_section "" "users" "$USER_ECDSA_KEY"
        updated=true
      fi

      if ! key_exists_in_section "" "systems"; then
        echo "Adding '$HOST_IDENTIFIER' ECDSA P-384 host key to systems in $KEYS_FILE..."
        insert_key_in_section "" "systems" "$HOST_ECDSA_KEY"
        updated=true
      fi

      if ! key_exists_in_section "agenix" "users"; then
        echo "Adding '$HOST_IDENTIFIER' Ed25519 user key to agenix.users in $KEYS_FILE..."
        insert_key_in_section "agenix" "users" "$USER_ED25519_KEY"
        updated=true
      fi

      if ! key_exists_in_section "agenix" "systems"; then
        echo "Adding '$HOST_IDENTIFIER' Ed25519 host key to agenix.systems in $KEYS_FILE..."
        insert_key_in_section "agenix" "systems" "$HOST_ED25519_KEY"
        updated=true
      fi

      if [ "$updated" = true ]; then
        nix fmt "$KEYS_FILE" 2>/dev/null || true
        echo "Successfully updated $KEYS_FILE."
      else
        echo "All keys for '$HOST_IDENTIFIER' already exist in $KEYS_FILE."
      fi
    }

    rekey_secrets() {
      echo ""
      echo "Attempting to rekey secrets with agenix..."
      if (cd "$REPO_DIR/secrets" && agenix --rekey 2>/dev/null); then
        echo "==> [OK] Secrets rekeyed successfully!"
      else
        echo "==> [NOTICE] Rekey skipped or failed (expected on a new machine that does not possess an authorized private key yet)."
        echo "    Next steps:"
        echo "    1. Commit and push the updated secrets/keys.nix."
        echo "    2. On an authorized machine (e.g. framework16), run: cd secrets && agenix --rekey"
        echo "    3. Commit and push the re-encrypted .age files."
        echo "    4. On this machine, pull and rebuild (nrs) to activate secrets."
      fi
    }

    remove_legacy_gitlab_ssh_key() {
      if [ -z "$USER_ED25519_KEY" ]; then
        return 0
      fi

      local keys_json
      if ! keys_json=$(glab api user/keys 2>/dev/null); then
        return 0
      fi

      local -a legacy_key_ids=()
      mapfile -t legacy_key_ids < <(
        printf '%s\n' "$keys_json" |
          jq -r --arg key "$USER_ED25519_KEY" '.[] | select((.key | split(" ") | .[0:2] | join(" ")) == $key) | .id' 2>/dev/null || true
      )

      local legacy_key_id
      for legacy_key_id in "''${legacy_key_ids[@]}"; do
        [ -n "$legacy_key_id" ] || continue
        echo "Removing legacy Ed25519 SSH key (ID $legacy_key_id) from GitLab..."
        if glab ssh-key delete "$legacy_key_id" >/dev/null 2>&1; then
          echo "==> [OK] Removed legacy Ed25519 SSH key ($legacy_key_id) from GitLab."
        else
          echo "==> [WARN] Failed to remove legacy Ed25519 SSH key ($legacy_key_id) from GitLab."
        fi
      done
    }

    authenticate_gitlab() {
      local user_key_file="''${HOME}/.ssh/id_ecdsa.pub"
      local key_title="''${HOST_IDENTIFIER} (ecdsa-p384)"

      echo ""
      echo "--- GitLab Authentication (glab) ---"
      if glab auth status >/dev/null 2>&1; then
        echo "GitLab is already authenticated."
      else
        echo "Authenticating with GitLab..."
        if ! glab auth login --hostname gitlab.com --web --git-protocol ssh; then
          echo "GitLab authentication was skipped or failed."
          echo "==> [ACTION REQUIRED] Add this user public key to GitLab manually to allow git push:"
          echo "    https://gitlab.com/-/user_settings/ssh_keys"
          return 0
        fi
      fi

      echo "Ensuring SSH key is uploaded to GitLab as '$key_title'..."
      local glab_output
      local ecdsa_registered=false
      if glab_output=$(glab ssh-key add "$user_key_file" --title "$key_title" 2>&1); then
        echo "==> [OK] SSH key successfully added to GitLab!"
        ecdsa_registered=true
      elif echo "$glab_output" | grep -qi "already been taken"; then
        echo "==> [OK] SSH key already registered on GitLab."
        ecdsa_registered=true
      else
        echo "==> [WARN] Failed to add SSH key to GitLab:"
        echo "    $glab_output"
      fi

      echo "Verifying SSH connection to GitLab..."
      local ssh_output
      ssh_output=$(ssh -i "''${HOME}/.ssh/id_ecdsa" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -T git@gitlab.com 2>&1 || true)
      echo "$ssh_output"

      if [ "$ecdsa_registered" = true ] && echo "$ssh_output" | grep -qi "Welcome to GitLab"; then
        remove_legacy_gitlab_ssh_key
      fi
    }

    remove_legacy_github_ssh_key() {
      if [ -z "$USER_ED25519_KEY" ]; then
        return 0
      fi

      local keys_json
      if ! keys_json=$(gh api /user/keys 2>/dev/null); then
        return 0
      fi

      local -a legacy_key_ids=()
      mapfile -t legacy_key_ids < <(
        printf '%s\n' "$keys_json" |
          jq -r --arg key "$USER_ED25519_KEY" '.[] | select((.key | split(" ") | .[0:2] | join(" ")) == $key) | .id' 2>/dev/null || true
      )

      local legacy_key_id
      for legacy_key_id in "''${legacy_key_ids[@]}"; do
        [ -n "$legacy_key_id" ] || continue
        echo "Removing legacy Ed25519 SSH key (ID $legacy_key_id) from GitHub..."
        if gh ssh-key delete "$legacy_key_id" --yes >/dev/null 2>&1; then
          echo "==> [OK] Removed legacy Ed25519 SSH key ($legacy_key_id) from GitHub."
        else
          echo "==> [WARN] Failed to remove legacy Ed25519 SSH key ($legacy_key_id) from GitHub."
        fi
      done
    }

    authenticate_github() {
      local user_key_file="''${HOME}/.ssh/id_ecdsa.pub"
      local key_title="''${HOST_IDENTIFIER} (ecdsa-p384)"

      echo ""
      echo "--- GitHub Authentication (gh) ---"
      if gh auth status >/dev/null 2>&1; then
        echo "GitHub is already authenticated."
        if ! gh auth status 2>&1 | grep -q "admin:public_key"; then
          echo "Existing token lacks 'admin:public_key' scope. Refreshing credentials..."
          gh auth refresh -h github.com -s admin:public_key
        fi
      else
        echo "Authenticating with GitHub..."
        if ! gh auth login --hostname github.com --web --git-protocol ssh --skip-ssh-key -s admin:public_key; then
          echo "GitHub authentication was skipped or failed."
          return 0
        fi
      fi

      echo "Ensuring SSH key is uploaded to GitHub as '$key_title'..."
      local gh_output
      local ecdsa_registered=false
      if gh_output=$(gh ssh-key add "$user_key_file" --title "$key_title" 2>&1); then
        echo "==> [OK] $gh_output"
        ecdsa_registered=true
      elif echo "$gh_output" | grep -qi "already in use"; then
        echo "==> [OK] SSH key already registered on GitHub."
        ecdsa_registered=true
      else
        echo "==> [WARN] Failed to add SSH key to GitHub:"
        echo "    $gh_output"
      fi

      echo "Verifying SSH connection to GitHub..."
      local ssh_output
      ssh_output=$(ssh -i "''${HOME}/.ssh/id_ecdsa" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 || true)
      echo "$ssh_output"

      if [ "$ecdsa_registered" = true ] && echo "$ssh_output" | grep -qi "successfully authenticated"; then
        remove_legacy_github_ssh_key
      fi
    }

    authenticate_nordvpn() {
      echo ""
      echo "--- NordVPN Authentication ---"
      if nordvpn account 2>/dev/null | grep -qi "Email address"; then
        echo "NordVPN is already logged in."
      else
        echo "Opening browser to log into NordVPN..."
        nordvpn login || true

        echo ""
        read -r -p "Complete login in your browser, then press [Enter] to continue..."

        if ! nordvpn account 2>/dev/null | grep -qi "Email address"; then
          echo "Notice: NordVPN account does not appear logged in yet."
          return 0
        fi
        echo "==> [OK] NordVPN login successful!"
      fi

      echo "Configuring NordVPN LAN discovery..."
      nordvpn set lan-discovery on || true
      nordvpn set tray off || true
    }

    authenticate_atuin() {
      echo ""
      echo "--- Atuin Shell History Sync ---"
      if atuin status 2>/dev/null | grep -qi "logged in"; then
        echo "Atuin is already logged in."
        return 0
      fi

      if [ -f "/run/agenix/atuin-credentials" ]; then
        echo "Attempting auto-login using agenix credentials..."
        if atuin-auto-login 2>/dev/null; then
          echo "==> [OK] Atuin logged in successfully via agenix credentials."
          return 0
        fi
      fi

      echo "Atuin credentials are managed declaratively via agenix (secrets/atuin-credentials.age)."
      echo "Once secrets are rekeyed for this host, Atuin logs in automatically on rebuild."
    }

    authenticate_services() {
      echo ""
      echo "=========================================="
      echo "         Service Authentication           "
      echo "=========================================="
      authenticate_atuin
      authenticate_github
      authenticate_gitlab
      authenticate_nordvpn
    }

    print_reminders() {
      echo ""
      echo "=========================================="
      echo "    Post-Install Completed (Hands-Off)    "
      echo "=========================================="
      echo ""
      echo "Primary SSH public key (''${HOME}/.ssh/id_ecdsa.pub):"
      echo "  $USER_ECDSA_KEY"
      echo ""
      echo "Legacy agenix SSH public key (''${HOME}/.ssh/id_ed25519.pub):"
      echo "  $USER_ED25519_KEY"
      echo ""
      echo "Note: Unlock ~/.ssh/id_ecdsa once via GNOME Keyring (gcr-ssh-agent) to save"
      echo "      its passphrase in your Login keyring for unattended git-auto-sync."
      echo ""
      if [ "$WITH_AUTH" = false ]; then
        echo "Optional service authentication:"
        echo "  Run 'post-install --auth-only' to interactively authenticate services,"
        echo "  or authenticate individually whenever you are ready:"
        echo "    - Atuin:     Managed via agenix in secrets/atuin-credentials.age (auto-authenticated)"
        echo "    - GitHub:    gh auth login --hostname github.com --web --git-protocol ssh -s admin:public_key"
        echo "    - GitLab:    glab auth login --hostname gitlab.com --web --git-protocol ssh"
        echo "                 (or add key at https://gitlab.com/-/user_settings/ssh_keys)"
        echo "    - NordVPN:   nordvpn login"
        echo ""
      fi
      echo "Next steps:"
      echo "  1. Rebuild system to fetch private wallpapers into Nix store:"
      echo "     nrs"
      echo "  2. Commit and push host onboarding changes:"
      echo "     git lazy \"feat($HOST_IDENTIFIER): add host keys and hardware configuration\""
    }

    determine_host_identifier
    ensure_user_ssh_keys
    ensure_git_ssh_remote

    if [ "$AUTH_ONLY" = true ]; then
      authenticate_services
      echo ""
      echo "=========================================="
      echo "     Authentication Completed Successfully"
      echo "=========================================="
      exit 0
    fi

    seed_dolphin_state
    enroll_tpm2_luks
    ensure_host_ssh_keys
    update_keys_nix
    rekey_secrets

    if [ "$WITH_AUTH" = true ]; then
      authenticate_services
    fi

    print_reminders
  '';
}
