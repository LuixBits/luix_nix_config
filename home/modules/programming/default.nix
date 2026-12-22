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
    settings = {
      approval_policy = "on-request";
      sandbox_mode = "workspace-write";
      model = "gpt-6.2-sol";
      model_reasoning_effort = "xhigh";
      personality = "pragmatic";
    };
    context = ''
      # User-specific rules

      ## Azure CLI sign-in

      - When Azure needs authentication, run plain `az login` in the workstation's
        graphical session and wait for browser sign-in. If the browser cannot open,
        ask me to run `az login` in my terminal. Do not start device-code sign-in
        or send sign-in links in chat.

      ## Commit messages

      - Format commit subjects as `[App] Plain text description`.
      - Use the affected application's name with its normal capitalization, such as
        `[Roiguard]`, even when it is a module inside another application's repository.
      - Follow the closing bracket with a concise plain-text description. Do not use
        Conventional Commit prefixes such as `feat:`, `fix:`, or `test(roiguard):`.
      - Example: `[Roiguard] Fix PDF skip handling and record parity audit`.
    '';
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
    aiPackages.chatgpt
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
}
