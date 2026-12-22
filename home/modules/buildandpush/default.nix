{
  config,
  lib,
  networkHostName ? "pc",
  pkgs,
  ...
}:
let
  defaultFlake = "/etc/nixos";
  defaultHost = networkHostName;
  defaultNixArgs = lib.escapeShellArgs (
    lib.optional config.programs.buildandpush.impure "--impure"
  );
  scriptPath = lib.makeBinPath [
    pkgs.bash
    pkgs.coreutils
    pkgs.findutils
    pkgs.git
    pkgs.gitleaks
    pkgs.gnugrep
    pkgs.gnused
    pkgs.hostname
    pkgs.jq
    pkgs.nix
    pkgs.nixos-rebuild
    pkgs.util-linux
  ];

  pushConfigs = pkgs.writeShellScriptBin "pushconfigs" ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail
    export PATH=${scriptPath}:$PATH

    COMMIT_MSG="''${1:-[NixOS] Update configuration $(date -Iseconds)}"

    info()  { printf "\033[1;34m[INFO]\033[0m %s\n"  "$*"; }
    warn()  { printf "\033[1;33m[WARN]\033[0m %s\n"  "$*"; }
    error() { printf "\033[1;31m[ERR ]\033[0m %s\n"  "$*" >&2; }

    run_gitleaks() {
      local dir="$1"
      local privilege="$2"
      shift 2

      if [[ "$privilege" == "sudo" ]]; then
        sudo env PATH="${scriptPath}" ${pkgs.gitleaks}/bin/gitleaks "$@" "$dir"
      else
        ${pkgs.gitleaks}/bin/gitleaks "$@" "$dir"
      fi
    }

    scan_staged_secrets() {
      local dir="$1"
      local privilege="$2"

      info "Scanning staged changes in $dir for secrets..."
      if ! run_gitleaks "$dir" "$privilege" git \
        --pre-commit \
        --redact \
        --staged \
        --no-banner; then
        error "Secret scan failed for staged changes in $dir. Nothing was pushed."
        return 1
      fi
    }

    scan_repository_secrets() {
      local dir="$1"
      local privilege="$2"

      info "Scanning committed history in $dir for secrets before push..."
      if ! run_gitleaks "$dir" "$privilege" git \
        --redact \
        --no-banner; then
        error "Secret scan failed for committed history in $dir. Nothing was pushed."
        return 1
      fi
    }

    ensure_repo() {
      local dir="$1"
      if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        return 0
      else
        error "Not a git repo: $dir"
        return 1
      fi
    }

    sudo_git() {
      local dir="$1"
      shift
      if [[ -n "''${SSH_AUTH_SOCK:-}" ]]; then
        sudo env SSH_AUTH_SOCK="''${SSH_AUTH_SOCK}" git -C "$dir" "$@"
      else
        sudo git -C "$dir" "$@"
      fi
    }

    push_normal() {
      local dir="$1"
      info "Committing & pushing $dir (as current user)…"
      git -C "$dir" add -A
      if ! git -C "$dir" diff --cached --quiet; then
        scan_staged_secrets "$dir" normal
        git -C "$dir" commit -m "$COMMIT_MSG"
      else
        info "No staged changes in $dir; skipping commit."
      fi
      local current_branch
      current_branch="$(git -C "$dir" rev-parse --abbrev-ref HEAD)"
      scan_repository_secrets "$dir" normal
      git -C "$dir" push -u origin "$current_branch"
    }

    push_with_sudo() {
      local dir="$1"
      info "Committing & pushing $dir via sudo (preserving SSH agent)…"
      if [[ -z "''${SSH_AUTH_SOCK:-}" ]]; then
        warn "SSH_AUTH_SOCK not set; your SSH key may not be available under sudo."
      fi
      sudo_git "$dir" add -A
      if ! sudo_git "$dir" diff --cached --quiet; then
        scan_staged_secrets "$dir" sudo
        sudo_git "$dir" commit -m "$COMMIT_MSG"
      else
        info "No staged changes in $dir; skipping commit."
      fi
      local current_branch
      current_branch="$(sudo_git "$dir" rev-parse --abbrev-ref HEAD)"
      scan_repository_secrets "$dir" sudo
      sudo_git "$dir" push -u origin "$current_branch"
    }

    push_repo() {
      local dir="$1"
      ensure_repo "$dir" || return 0

      if ! git -C "$dir" remote get-url origin >/dev/null 2>&1; then
        warn "No 'origin' remote in $dir. Skipping."
        return 0
      fi

      if [[ -w "$dir/.git" || -w "$dir/.git/config" ]]; then
        push_normal "$dir"
      else
        push_with_sudo "$dir"
      fi
    }

    main() {
      local -a repos=(
        "$HOME/dotfiles"
        "${defaultFlake}"
        "/etc/nixos"
      )

      declare -A seen=()

      for dir in "''${repos[@]}"; do
        [[ -d "$dir" ]] || continue
        local resolved
        resolved="$(readlink -f "$dir" 2>/dev/null || printf '%s' "$dir")"
        if [[ -n "''${seen[$resolved]:-}" ]]; then
          continue
        fi
        push_repo "$resolved"
        seen["$resolved"]=1
      done

      info "Done."
    }

    main "$@"
  '';

  flakeonly = pkgs.writeShellScriptBin "flakeonly" ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail
    export PATH=${scriptPath}:$PATH
    NIX_ARGS=(${defaultNixArgs})

    info()  { printf "\033[1;34m[INFO]\033[0m %s\n"  "$*"; }
    warn()  { printf "\033[1;33m[WARN]\033[0m %s\n"  "$*"; }
    error() { printf "\033[1;31m[ERR ]\033[0m %s\n"  "$*" >&2; }

    ${builtins.readFile ./preflight.sh}

    FLAKE_RAW="''${CONFIG_FLAKE:-${defaultFlake}}"
    if [[ -d "$FLAKE_RAW" ]]; then
      # Always resolve local directories through path:. Git-style local flake
      # refs omit untracked files, including generated hardware configuration
      # during the first Framework switch.
      FLAKE_REF="path:$(readlink -f "$FLAKE_RAW")"
    else
      FLAKE_REF="$FLAKE_RAW"
    fi
    HOST="''${CONFIG_HOST:-${defaultHost}}"

    if [[ $# -gt 0 ]]; then
      case "$1" in
        framework|l|pc)
          HOST="$1"
          shift
          ;;
        *)
          error "Usage: flakeonly [framework|l|pc]"
          exit 2
          ;;
      esac
    fi

    nix flake update --flake "$FLAKE_REF"
    preflight_host_identity "$HOST"
    preflight_fs_guard "$HOST"
    # Root builds can bypass nix-daemon, so pass its system CA setting after sudo.
    sudo env NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
      nixos-rebuild switch "''${NIX_ARGS[@]}" --flake "''${FLAKE_REF}#''${HOST}"
  '';

  syncNoctalia = pkgs.writeShellScriptBin "syncnoctalia" ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail
    export PATH=${scriptPath}:$PATH

    info()  { printf "\033[1;34m[INFO]\033[0m %s\n"  "$*"; }
    info "Noctalia v5 no longer uses the old JSON sync workflow."
    info "Declarative Noctalia settings live in home/modules/niri/noctalia/default.nix."
  '';

  buildall = pkgs.writeShellScriptBin "buildall" ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail
    export PATH=${scriptPath}:$PATH
    NIX_ARGS=(${defaultNixArgs})

    info()  { printf "\033[1;34m[INFO]\033[0m %s\n"  "$*"; }
    warn()  { printf "\033[1;33m[WARN]\033[0m %s\n"  "$*"; }
    error() { printf "\033[1;31m[ERR ]\033[0m %s\n"  "$*" >&2; }

    ${builtins.readFile ./preflight.sh}
    ${builtins.readFile ./sync-repo.sh}

    FLAKE_RAW="''${CONFIG_FLAKE:-${defaultFlake}}"
    if [[ -d "$FLAKE_RAW" ]]; then
      # Always resolve local directories through path:. Git-style local flake
      # refs omit untracked files, including generated hardware configuration
      # during the first Framework switch.
      FLAKE_REF="path:$(readlink -f "$FLAKE_RAW")"
    else
      FLAKE_REF="$FLAKE_RAW"
    fi
    usage() {
      echo "Usage: buildall [--no-pull] [--no-update] [--no-push] [--impure] [--sync-noctalia] <framework|l|pc> [commit-message...]" >&2
      exit "''${1:-2}"
    }

    SYNC_NOCTALIA=0
    PULL=1
    UPDATE=1
    PUSH=1
    HOST=""

    while [[ $# -gt 0 ]]; do
      case "$1" in
        --help|-h)
          usage 0
          ;;
        --no-pull)
          PULL=0
          shift
          ;;
        --no-update)
          UPDATE=0
          shift
          ;;
        --no-push)
          PUSH=0
          shift
          ;;
        --impure)
          NIX_ARGS=(--impure)
          shift
          ;;
        --sync-noctalia)
          SYNC_NOCTALIA=1
          shift
          ;;
        framework|l|pc)
          HOST="$1"
          shift
          break
          ;;
        *)
          usage
          ;;
      esac
    done

    if [[ -z "$HOST" ]]; then
      usage
    fi

    LIVE_HOST="$(read_live_hostname)"
    if [[ "$HOST" != "$LIVE_HOST" ]]; then
      error "Target '$HOST' is not this machine's live hostname '$LIVE_HOST'."
      exit 1
    fi

    if [[ "$PULL" -eq 1 ]]; then
      sync_flake_repo "$FLAKE_RAW"
    else
      check_repo_ready "$FLAKE_RAW"
      info "Using local configuration without Git sync."
    fi

    MSG="''${*:-[NixOS] Update configuration $(date -Iseconds)}"

    if [[ "$SYNC_NOCTALIA" -eq 1 ]]; then
      syncnoctalia "$HOST"
    fi

    if [[ "$UPDATE" -eq 1 ]]; then
      nix flake update --flake "$FLAKE_REF"
    fi
    preflight_host_identity "$HOST"
    preflight_fs_guard "$HOST"
    # Root builds can bypass nix-daemon, so pass its system CA setting after sudo.
    sudo env NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
      nixos-rebuild switch "''${NIX_ARGS[@]}" --flake "''${FLAKE_REF}#''${HOST}"
    if [[ "$PUSH" -eq 1 ]]; then
      pushconfigs "$MSG"
    fi
  '';

  pushonly = pkgs.writeShellScriptBin "pushonly" ''
    #!${pkgs.bash}/bin/bash
    set -euo pipefail
    export PATH=${scriptPath}:$PATH
    exec pushconfigs "''${1:-}"
  '';
in
{
  options.programs.buildandpush.impure = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Enable impure evaluation in buildall and flakeonly when this user's
      system configuration imports local files outside the flake, such as a
      company CA certificate. Applies to preflight checks and rebuilding.
    '';
  };

  config = {
    home.file.".agents/skills/verify-nixos-host" = {
      source = ./skill;
      force = true;
    };

    home.file.".codex/skills/verify-nixos-host" = {
      source = ./skill;
      force = true;
    };

    home.packages = [
      buildall
      flakeonly
      pushonly
      pushConfigs
      syncNoctalia
    ];
  };
}
