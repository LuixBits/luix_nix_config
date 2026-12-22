{
  config,
  lib,
  pkgs,
  securityJobs,
  ...
}:
let
  messages = {
    detection = "ClamAV detected a potential threat. Check the ClamAV journal.";
    eicar = "ClamAV detected the harmless EICAR test signature.";
    limit = "ClamAV reached an inspection limit. Review the file before opening it.";
  };
  eventUnits =
    f: lib.mapAttrs' (event: message: lib.nameValuePair "security-${event}" (f event message)) messages;
in
{
  imports = [ ./checked.nix ];

  programs.fish = {
    shellAbbrs = {
      sd = "security-daily";
      sw = "security-weekly";
      sf = "security-freshclam";
      st = "security-test";
      sl = "systemctl list-timers --all 'security-*' 'clamav-*'";
      sr = "cd ~/Documents/Security-Reports";
      sb = "buildchecked";
      sbu = "buildchecked --update";
    };
    functions = lib.mapAttrs (_: unit: ''
      command systemctl --system --no-ask-password --no-block start ${unit}; or return 1
      echo "${unit} queued or already running."
    '') securityJobs;
  };

  home.packages = [
    (pkgs.writeShellScriptBin "security-test" ''
      exec ${pkgs.python3}/bin/python3 -IB ${./probe.py} ${lib.escapeShellArg "${config.home.homeDirectory}/Downloads"}
    '')
  ];

  # clamd only updates fixed marker files. Desktop access stays in the user session.
  systemd.user.paths = eventUnits (
    event: _: {
      Unit.Description = "Watch for ClamAV ${event} events";
      Path.PathChanged = "/run/clamav/${event}";
      Install.WantedBy = [ "default.target" ];
    }
  );
  systemd.user.services = eventUnits (
    event: message: {
      Unit.Description = "Notify about ClamAV ${event} events";
      Service = {
        Type = "oneshot";
        ExecStart = ''${pkgs.libnotify}/bin/notify-send -u ${
          if event == "eicar" then "normal" else "critical"
        } ClamAV "${message}"'';
      };
    }
  );
}
