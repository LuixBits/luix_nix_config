{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  aiPackages = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  pkgsUnstable = import inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfree = true;
  };
  writeCodexDefaults = pkgs.writeShellScript "write-codex-defaults" ''
    set -eu

    config_file="$1"
    tmp_file="$config_file.tmp.$$"
    trap 'rm -f "$tmp_file"' EXIT

    ${pkgs.gawk}/bin/awk '
      BEGIN {
        print "approval_policy = \"on-request\""
        print "sandbox_mode = \"workspace-write\""
        print "model = \"gpt-6.2-sol\""
        print "model_reasoning_effort = \"xhigh\""
        print "personality = \"pragmatic\""
      }
      /^[[:space:]]*\[/ { in_table = 1 }
      !in_table && /^[[:space:]]*(approval_policy|sandbox_mode|model|model_reasoning_effort|personality)[[:space:]]*=/ { next }
      NR == 1 && $0 != "" { print "" }
      { print }
    ' "$config_file" > "$tmp_file"

    ${pkgs.coreutils}/bin/mv "$tmp_file" "$config_file"
    ${pkgs.coreutils}/bin/chmod 0600 "$config_file"
    trap - EXIT
  '';
in
{
  imports = [
    ./statuslines.nix
    ../graphify
    ../kimi-code
    ../sentry-cli
  ];

  programs.graphify.enable = true;
  programs.kimiCode.enable = true;
  programs.sentryCli.enable = true;

  programs.codex = {
    enable = true;
    package = aiPackages.codex;
    context = ''
      # User-specific rules

      Before handing off a long task, use the post-task-review skill.

      When three or more choices are open for Luix, or work is ready to be judged,
      ask with the decision-page skill: a picture per answer, one click.

      ## Commit messages

      - Format commit subjects as `[App] Plain text description`.
      - Use the affected application's name with its normal capitalization, such as
        `[Roiguard]`, even when it is a module inside another application's repository.
      - Follow the closing bracket with a concise plain-text description. Do not use
        Conventional Commit prefixes such as `feat:`, `fix:`, or `test(roiguard):`.
      - Example: `[Roiguard] Fix PDF skip handling and record parity audit`.
    '';
  };

  programs.claude-code = {
    enable = true;
    package = aiPackages.claude-code;
  };

  programs.vscode = {
    enable = true;
    # Stable's 1.144 package still patches the removed @vscode/ripgrep/bin/rg.
    # Use the corrected upstream recipe until that fix reaches stable.
    package = pkgsUnstable.vscode;
    profiles.default.userSettings = {
      "terminal.integrated.defaultProfile.linux" = "fish";
      "terminal.integrated.profiles.linux".fish.path = "${pkgs.fish}/bin/fish";
    };
  };

  home.packages = with pkgs; [
    aiPackages.antigravity-cli
    aiPackages.gemini-cli
    aiPackages.opencode
    bubblewrap
    dbeaver-bin
    gcc
    gnumake
    jdk
    lua
    lua51Packages.lz-n
    luarocks-nix
    nodejs_26
    pnpm
    (php83.buildEnv {
      extraConfig = ''
        memory_limit = 4G
        upload_max_filesize = 500M
        post_max_size = 500M
      '';
    })
    python3
    whois
    dig
    nmap
  ];

  home.activation.ensureCodexConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    codex_dir="${config.home.homeDirectory}/.codex"
    config_file="$codex_dir/config.toml"

    run mkdir -p "$codex_dir"

    if [ -L "$config_file" ]; then
      link_target="$(readlink "$config_file")"
      mutable_copy="$config_file.hm-mutable"
      run cp -f "$link_target" "$mutable_copy"
      run rm -f "$config_file"
      run mv -f "$mutable_copy" "$config_file"
    fi

    if [ ! -e "$config_file" ]; then
      run install -m 0600 /dev/null "$config_file"
    fi

    run ${writeCodexDefaults} "$config_file"
  '';
}
