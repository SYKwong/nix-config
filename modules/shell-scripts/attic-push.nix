{
  pkgs,
  logHelpers,
  ...
}:

pkgs.writeShellApplication {
  name = "attic-push";

  runtimeInputs = [
    pkgs.attic-client
    pkgs.coreutils
    pkgs.systemd
  ];

  text = ''
    ${logHelpers}

    TOKEN_FILE="/run/agenix/attic-push-token"
    CACHE_URL="https://cache.kyle-kwong.com"
    CACHE_NAME="homelab"

    background=false
    if [ "''${1:-}" = "--background" ]; then
      background=true
      shift
    fi

    if [ "$#" -eq 0 ]; then
      exit 0
    fi

    if [ ! -r "$TOKEN_FILE" ]; then
      exit 0
    fi

    resolved_paths=()
    for arg in "$@"; do
      resolved=$(readlink -f "$arg" 2>/dev/null || true)
      case "$resolved" in
        /nix/store/*)
          if [ -e "$resolved" ]; then
            resolved_paths+=("$resolved")
          fi
          ;;
        *)
          log_error "Refusing non-store path: $arg" >&2
          exit 1
          ;;
      esac
    done

    if [ "''${#resolved_paths[@]}" -eq 0 ]; then
      exit 0
    fi

    if [ "$background" = true ]; then
      exec systemd-run \
        --quiet \
        --no-block \
        --unit="attic-push-$(date +%s)-$$" \
        --description="Push NixOS closures to Attic cache ($CACHE_NAME)" \
        /run/current-system/sw/bin/attic-push "''${resolved_paths[@]}"
    fi

    tmp_cfg=$(mktemp -d)
    trap 'rm -rf "$tmp_cfg"' EXIT

    token=$(tr -d '\r\n' <"$TOKEN_FILE")
    if [ -z "$token" ]; then
      exit 0
    fi

    if ! XDG_CONFIG_HOME="$tmp_cfg" attic login "$CACHE_NAME" "$CACHE_URL" "$token" >/dev/null 2>&1; then
      log_warn "Attic login failed for $CACHE_URL ($CACHE_NAME); skipping cache push." >&2
      exit 0
    fi

    XDG_CONFIG_HOME="$tmp_cfg" attic push "$CACHE_NAME" "''${resolved_paths[@]}" || \
      log_warn "Attic cache push failed (continuing)." >&2
  '';
}
