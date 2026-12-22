# User tools and preferences required by the work environment.
{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  codexHome = "${config.home.homeDirectory}/.codex";
  report = "${config.xdg.stateHome}/siga-workstation-check/latest.json";
  weeklyReview = pkgs.writeText "siga-weekly-review.json" (builtins.toJSON {
    codex = "${config.programs.codex.package}/bin/codex";
    flatpak = "${pkgs.flatpak}/bin/flatpak";
    systemctl = "${pkgs.systemd}/bin/systemctl";
    workspace = "${config.home.homeDirectory}/siga/webshop";
    # This second process only interprets evidence. The fixed reader below
    # retrieves the policy with the signed-in connection before it starts.
    reviewerArgs = [
      "exec" "--ephemeral" "--ignore-user-config" "--skip-git-repo-check"
      "--sandbox" "read-only"
      "-c" ''approval_policy="on-request"'' "-c" ''approvals_reviewer="auto_review"''
      "-c" ''web_search="disabled"''
    ] ++ lib.concatMap (feature: [ "--disable" feature ]) [
      "shell_tool" "unified_exec" "apps" "plugins" "hooks" "multi_agent" "multi_agent_v2"
      "computer_use" "browser_use" "browser_use_external" "remote_control"
    ];
  });
  # Resolve these local launchers' Nix store aliases when applying the rules.
  workstationPolicy = pkgs.writeText "codex-workstation-policy.json" (builtins.toJSON {
    desktopRules = [
      {
        executable = "/run/current-system/sw/bin/niri";
        arguments = [ ];
        decision = "forbidden";
        justification = "The workstation policy reserves desktop compositor access for the user.";
      }
      {
        executable = "${config.xdg.dataHome}/nixos-dev-vm/package/bin/nixos-dev-vm";
        arguments = [ "view" ];
        decision = "forbidden";
        justification = "The workstation policy reserves the graphical VM viewer for the user.";
      }
    ];
    retiredApprovals = {
      prefixes = [ [ "niri" "msg" ] [ "nixos-dev-vm" "view" ] ];
      exact = [ [ "docker" "compose" ] ];
      interpreters = [ "bash" "sh" "node" "python" "python3" ];
      tempDirectories = [ "/tmp/" "/var/tmp/" ];
      scriptExtensions = [ ".js" ".mjs" ".cjs" ".sh" ".bash" ".py" ];
    };
  });
in
{
  imports = [
    ../teams
  ];

  programs.codex.settings = {
    approvals_reviewer = "auto_review";
    features = {
      computer_use = false;
      remote_control = false;
      browser_use = false;
      browser_use_external = false;
      browser_use_full_cdp_access = false;
    };
    shell_environment_policy = {
      "inherit" = "core";
      ignore_default_excludes = false;
      exclude = [ "DISPLAY" "WAYLAND_DISPLAY" "NIRI_SOCKET" "XAUTHORITY" ];
    };
  };

  home.file.".codex/rules/siga-docker-compose.rules".text = ''
    prefix_rule(pattern=["docker", "compose"], decision="prompt")
  '';

  home.activation.ensureWorkstationCodexRules = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${pkgs.python3}/bin/python3 ${./codex_workstation.py} --sync-rules \
      ${workstationPolicy} ${lib.escapeShellArg codexHome}
  '';

  systemd.user.services.siga-workstation-check = {
    Unit.Description = "Record local workstation safeguards for the weekly system check";
    Unit.OnSuccess = [ "siga-workstation-review.service" ];
    Unit.OnFailure = [ "siga-workstation-review.service" ];
    Service = {
      Type = "oneshot";
      ExecStart = lib.escapeShellArgs [
        "${pkgs.python3}/bin/python3" "-B" "${./codex_workstation.py}" "--check"
        "${workstationPolicy}" codexHome config.home.homeDirectory report
      ];
      NoNewPrivileges = true;
      SystemCallFilter = "~@network-io";
      SystemCallErrorNumber = "EPERM";
      UMask = "0077";
      TimeoutStartSec = "60s";
    };
  };
  systemd.user.services.siga-workstation-review = {
    Unit.Description = "Review workstation evidence against the current SIGA policy";
    Service = {
      Type = "oneshot";
      ExecStart = lib.escapeShellArgs [
        "${pkgs.python3}/bin/python3" "-B" "${./codex_workstation.py}" "--weekly"
        "${workstationPolicy}" codexHome config.home.homeDirectory "${weeklyReview}"
        "${config.xdg.stateHome}/siga-workstation-check/weekly.json"
      ];
      NoNewPrivileges = true;
      UMask = "0077";
      TimeoutStartSec = "8min";
    };
  };
  systemd.user.timers.siga-workstation-check = {
    Unit.Description = "Check local workstation safeguards each Monday";
    Timer = {
      OnCalendar = "Mon *-*-* 09:00:00 Europe/Zurich";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };

  programs.git = {
    enable = true;
    lfs.enable = true;
    settings = {
      user = {
        name = "Luiz Perren";
        email = "luiz.perren@siga.swiss";
      };
      init.defaultBranch = "main";
      pull.rebase = false;
      color.ui = "auto";
      core.editor = "vim";
      credential.helper = "cache";
    };
  };

  programs.ssh.settings."ssh.dev.azure.com" = {
    User = "git";
    IdentityFile = "${config.home.homeDirectory}/.ssh/azure_devops";
    IdentitiesOnly = true;
  };

  programs.java = {
    enable = true;
    package = pkgs.jdk;
  };

  programs.fish.shellAliases = {
    pia = "pia-setup --connect";
    piaoff = "pia-setup --disconnect";
  };

  home.sessionPath = [
    "${config.home.homeDirectory}/siga/roiguard/bin"
    "${config.home.homeDirectory}/siga/webshop/src/html/bin"
    "${config.home.homeDirectory}/siga/bincommands/bin"
  ];

  # Azure CLI/Python requests must use the system bundle, which includes the
  # SIGA Gateway CA alongside the normal public certificate authorities.
  home.sessionVariables.REQUESTS_CA_BUNDLE = "/etc/ssl/certs/ca-certificates.crt";

  # The paired system work module imports the company CA from a local file.
  # Plain rebuild-helper invocations must allow that read automatically.
  programs.buildandpush.impure = true;

  programs.herdr.siga.enable = true;

  xdg.configFile."fish/completions/siga.fish".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/siga/bincommands/completions/siga.fish";

  home.packages = with pkgs; [
    azure-cli
    brave
    osConfig.services.cloudflare-warp.package
    deckmaster
    filezilla
    go
    htop
    jq
    kubectl
    kubelogin
    mysql84
    openssl
    php83Packages.composer
    spotify
    vivaldi
    vim
  ];
}
