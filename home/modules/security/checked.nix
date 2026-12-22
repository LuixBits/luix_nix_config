{
  config,
  lib,
  networkHostName,
  pkgs,
  securityTools,
  ...
}:
{
  home.packages = [
    (pkgs.writeShellApplication {
      name = "buildchecked";
      runtimeInputs = with pkgs; [
        coreutils
        git
        hostname
        jq
        nix
        util-linux
        securityTools.vulnix
      ];
      text = ''
        info()  { printf '%s\n' "$*"; }
        error() { printf '%s\n' "$*" >&2; }
        ${builtins.readFile ../buildandpush/preflight.sh}

        host=${lib.escapeShellArg networkHostName}
        update=false
        if [[ "''${1-}" == --update ]]; then
          update=true
          shift
        fi
        if [[ $# -gt 1 || "''${1-$host}" != "$host" ]]; then
          error "Usage: buildchecked [--update] [$host]"
          exit 2
        fi
        if [[ "$(read_live_hostname)" != "$host" ]]; then
          error "This helper is only for $host."
          exit 1
        fi

        # Use Nix's Git filtering for the checkout. Include new files in
        # the index before review so ignored and private files stay out.
        FLAKE_REF=$(realpath -e "''${CONFIG_FLAKE:-/etc/nixos}")
        if "$update"; then
          info "Updating the two nixpkgs inputs in $FLAKE_REF/flake.lock"
          nix flake update --option accept-flake-config false --option require-sigs true \
            --flake "$FLAKE_REF" nixpkgs nixpkgs-unstable
          git -C "$FLAKE_REF" diff HEAD -- flake.lock
        fi
        NIX_ARGS=(--no-update-lock-file --option require-sigs true --option accept-flake-config false
          ${lib.optionalString config.programs.buildandpush.impure "--impure"})
        target="$FLAKE_REF#nixosConfigurations.$host.config"

        # Bind both guards and the expected build output to one evaluation,
        # even when the checkout or an impure input changes during review.
        plan=$(nix eval "''${NIX_ARGS[@]}" --json "$target" --apply 'c: {
          host = c.networking.hostName;
          root = c.fileSystems."/".device;
          boot = c.fileSystems."/boot".device;
          output = c.system.build.toplevel.outPath;
        }')
        if [[ "$(jq -er .host <<< "$plan")" != "$host" ]]; then
          error "The configuration hostname differs from $host."
          exit 1
        fi
        root=$(jq -er .root <<< "$plan")
        boot=$(jq -er .boot <<< "$plan")
        expected=$(jq -er .output <<< "$plan")
        check_fs_match / "$root" root
        check_fs_match /boot "$boot" boot

        # Keep the candidate rooted until the review and any switch finish.
        work=$(mktemp -d)
        trap 'rm -f -- "$work/system"; rmdir -- "$work"' EXIT
        current=$(realpath -e /run/current-system)
        candidate=$(nix build "''${NIX_ARGS[@]}" --out-link "$work/system" \
          --print-out-paths "$target.system.build.toplevel")
        if [[ "$candidate" != "$expected" || "$candidate" != /nix/store/*-nixos-system-* ]]; then
          error "The build differs from the preflight. Run buildchecked again."
          exit 1
        fi
        nix store diff-closures "$current" "$candidate"
        ${pkgs.python3}/bin/python3 -I ${./vulnerabilities.py} "$current" "$candidate"

        info "Reviewed candidate: $candidate"
        if ! read -r -p 'Type switch to activate this path, or press Enter to stop: ' answer </dev/tty \
          || [[ "$answer" != switch ]]; then
          info "No activation requested."
          exit 0
        fi
        if [[ "$(read_live_hostname)" != "$host" || "$(realpath -e /run/current-system)" != "$current" ]]; then
          error "The active system changed. Run buildchecked again."
          exit 1
        fi
        check_fs_match / "$root" root
        check_fs_match /boot "$boot" boot
        /run/wrappers/bin/sudo ${pkgs.nixos-rebuild-ng}/bin/nixos-rebuild \
          switch --no-reexec --store-path "$candidate"
      '';
    })
  ];
}
