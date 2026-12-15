{ config, lib, pkgs, ... }:
let
  python = pkgs.python3.withPackages (ps: [ ps.tomlkit ]);
  mergeCodex = lib.escapeShellArgs [
    "${python}/bin/python3" "-B" "${./configure_statuslines.py}"
    "${config.home.file.".codex/config.toml".source}"
    "${config.home.homeDirectory}/.codex/config.toml"
  ];
  kimiStatusline = pkgs.writeShellScriptBin "kimi-statusline" ''
    exec ${pkgs.python3}/bin/python3 ${./kimi_statusline.py} "$@"
  '';
in
{
  home.packages = [ kimiStatusline ];

  programs.codex.settings.tui = {
    status_line = [
      "model-with-reasoning"
      # Displayed when the account provides Enterprise cost data.
      "estimated-thread-cost"
      "total-input-tokens"
      "total-output-tokens"
      "context-remaining"
      "five-hour-limit"
      "weekly-limit"
      "current-dir"
      "git-branch"
      "permissions"
    ];
    keymap.chat.edit_queued_message = [ "alt-q" "shift-left" "alt-up" ];
  };

  # Use Home Manager's generated settings as input. Codex and Herdr need
  # a writable config.toml for project trust, hooks and interactive changes.
  home.file.".codex/config.toml".enable = false;
  home.activation.ensureCodexConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${mergeCodex}
  '';

  # Reconcile after Herdr and Graphify have written their own settings.
  home.activation.ensureAgentStatuslines = lib.hm.dag.entryAfter [
    "ensureCodexConfig"
    "ensureHerdrAgentIntegrations"
    "ensureGraphifyAgentIntegrations"
  ] ''
    run ${mergeCodex} \
      ${lib.escapeShellArg "${config.home.homeDirectory}/.kimi-code/tui.toml"} \
      ${lib.escapeShellArg "${kimiStatusline}/bin/kimi-statusline"}
  '';

  # Kimi Code gives custom footer commands only 300 ms. Keep quotas cached by
  # a background fetcher so the synchronous statusline render stays fast.
  systemd.user.services.kimi-statusline-refresh = {
    Unit = {
      Description = "Refresh Kimi Code quota cache for the status line";
      After = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${kimiStatusline}/bin/kimi-statusline --fetch-quotas";
    };
  };

  systemd.user.timers.kimi-statusline-refresh = {
    Unit.Description = "Keep Kimi Code quota cache fresh";
    Timer = {
      OnBootSec = "30";
      OnUnitActiveSec = "30";
      Persistent = true;
      Unit = "kimi-statusline-refresh.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
