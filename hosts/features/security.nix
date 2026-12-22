# System privileges are needed for fanotify, protected evidence and the host audit.
# The matching Home Manager tools are imported only for the primary user here.
{
  config,
  inputs,
  lib,
  pkgs,
  primaryUser,
  ...
}:
let
  user = config.users.users.${primaryUser};
  downloads = "${user.home}/Downloads";
  newer = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  # Follow stable upstream releases in either existing input. Ignore prereleases.
  latest =
    name:
    let
      releases = lib.filter (p: builtins.match "[0-9]+(\\.[0-9]+)+" p.version != null) [
        pkgs.${name}
        newer.${name}
      ];
    in
    lib.head (lib.sort (a: b: lib.versionOlder b.version a.version) releases);
  tools = lib.genAttrs [ "clamav" "lynis" "vulnix" ] latest;
  inherit (tools) clamav;
  maxMiB = {
    daily = 256;
    weekly = 1024;
  };
  cpuPercent = 50;
  schedules = {
    daily = "*-*-* 12:15:00";
    weekly = "Fri *-*-* 12:30:00";
  };
  # The Fish commands and the start-only policy share an exact allowlist.
  securityJobs = {
    security-daily = "security-daily.service";
    security-weekly = "security-weekly.service";
    security-freshclam = "clamav-freshclam.service";
  };
  settings = pkgs.writeText "security-settings.json" (
    builtins.toJSON {
      inherit downloads maxMiB cpuPercent;
      versions = lib.mapAttrs (_: package: package.version) tools;
      user = primaryUser;
      home = user.home;
      socket = config.services.clamav.daemon.settings.LocalSocket;
      probe = ../../home/modules/security/probe.py;
      publish = ../../home/modules/security/publish.py;
      vulnerabilities = ../../home/modules/security/vulnerabilities.py;
      daily = map (path: "${user.home}/${path}") [
        "Downloads"
        ".local/bin"
        ".config/autostart"
        ".config/systemd/user"
        ".local/share/systemd/user"
        ".profile"
        ".bashrc"
        ".bash_profile"
        ".bash_login"
        ".zshenv"
        ".zprofile"
        ".zshrc"
        ".zlogin"
        ".config/fish/config.fish"
        ".config/fish/conf.d"
        ".config/fish/functions"
      ];
      weekly = [
        user.home
        "/etc"
        "/root"
        "/boot"
        "/opt"
        "/srv"
        "/usr/local"
        "/tmp"
        "/var/tmp"
        "/var/spool"
      ];
    }
  );
  virusEvent = pkgs.writeShellScript "clamav-event" ''
    # No filenames or signature names in a shell command.
    case "$CLAM_VIRUSEVENT_VIRUSNAME" in
      *Eicar*|*EICAR*) event=eicar ;;
      Heuristics.Limits.Exceeded*) event=limit ;;
      *) event=detection ;;
    esac
    exec ${pkgs.coreutils}/bin/touch "/run/clamav/$event"
  '';
  failure = [ "security-failed@%n.service" ];
  needsAlert = pkgs.writeShellScript "security-needs-alert" ''
    # Exit 3 means the reporter already handled the incomplete scan.
    case "$1" in
      security-daily.service|security-weekly.service)
        test "$(${pkgs.systemd}/bin/systemctl show --value -p ExecMainStatus "$1")" != 3 ;;
    esac
  '';
  scan = kind: {
    description = "Local ${kind} security checks";
    wants = [
      "clamav-daemon.service"
      "clamav-clamonacc.service"
    ];
    after = [
      "clamav-daemon.service"
      "clamav-clamonacc.service"
    ];
    onFailure = failure;
    environment.LC_ALL = "C.UTF-8";
    path = [
      pkgs.systemd
      pkgs.nix
      pkgs.libnotify
      tools.lynis
      tools.vulnix
      "/run/current-system/sw"
    ];
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "security-reports";
      StateDirectoryMode = "0700";
      UMask = "0077";
      NoNewPrivileges = true;
      Nice = 15;
      IOSchedulingClass = "idle";
      IOWeight = 10;
      CPUQuota = "${toString cpuPercent}%";
      MemoryAccounting = true;
      # Wait for the other scan, including simultaneous persistent catch-up.
      # clamd is shared, so the client also meters the daemon's actual CPU time.
      ExecStart = "${pkgs.util-linux}/bin/flock /var/lib/security-reports/scan.lock ${pkgs.python3}/bin/python3 -IB ${./security} ${settings} ${kind}";
      TimeoutStartSec = "infinity";
    };
  };
  timer = calendar: {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = calendar;
      AccuracySec = "1s";
      Persistent = true;
      WakeSystem = false;
    };
  };
in
{
  home-manager.users.${primaryUser} = {
    imports = [ ../../home/modules/security ];
    _module.args.securityTools = tools;
    _module.args.securityJobs = securityJobs;
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id === "org.freedesktop.systemd1.manage-units" &&
          subject.user === ${builtins.toJSON primaryUser} && subject.local && subject.active &&
          action.lookup("verb") === "start" &&
          ${builtins.toJSON (builtins.attrValues securityJobs)}.indexOf(action.lookup("unit")) !== -1) {
        return polkit.Result.YES;
      }
    });
  '';

  # A separate feed cache prevents the desktop user from supplying data to
  # the privileged reporter. Only untrusted daemon access, never wheel.
  users.groups.security-vulnix = { };
  users.users.security-vulnix = {
    isSystemUser = true;
    group = "security-vulnix";
    home = "/var/cache/security-vulnix";
  };
  nix.settings.allowed-users = [ "security-vulnix" ];
  systemd.tmpfiles.rules = [
    "d /var/cache/security-vulnix 0700 security-vulnix security-vulnix -"
    "d ${downloads} :0700 :${primaryUser} :${user.group} -"
  ];

  services.clamav = {
    package = clamav;
    daemon = {
      enable = true;
      settings = {
        LocalSocketMode = "660";
        OnAccessIncludePath = downloads;
        OnAccessPrevention = true;
        OnAccessMaxFileSize = "${toString maxMiB.daily}M";
        OnAccessCurlTimeout = 30000;
        OnAccessDenyOnError = true;
        MaxFileSize = "${toString maxMiB.weekly}M";
        MaxScanSize = "1536M";
        AlertExceedsMax = true;
        VirusEvent = toString virusEvent;
        # clamd starts after freshclam. Synchronous NotifyClamd can deadlock
        # the first download against the socket waiting for clamd.
        SelfCheck = 300;
      };
    };
    clamonacc.enable = true;
    updater = {
      enable = true;
      frequency = 24;
      interval = "hourly";
      settings.OnOutdatedExecute = "${pkgs.coreutils}/bin/touch /var/lib/clamav/outdated-${clamav.version}";
    };
  };

  systemd.timers = {
    clamav-freshclam.timerConfig = {
      Persistent = true;
      WakeSystem = false;
    };
    security-daily = timer schedules.daily;
    security-weekly = timer schedules.weekly;
  };
  systemd.services = {
    clamav-freshclam = {
      onFailure = failure;
      environment.CURL_CA_BUNDLE = "/etc/ssl/certs/ca-certificates.crt";
      serviceConfig = {
        Nice = 10;
        IOSchedulingClass = "idle";
        TimeoutStartSec = "15min";
      };
    };
    clamav-daemon = {
      onFailure = failure;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = "5min";
        RuntimeDirectoryPreserve = true;
        MemoryAccounting = true;
      };
    };
    clamav-clamonacc = {
      onFailure = failure;
      after = [ "clamav-daemon.service" ];
      serviceConfig = {
        ExecStart = lib.mkForce "${clamav}/bin/clamonacc -F --fdpass --wait";
        Restart = "on-failure";
        RestartSec = "60s";
      };
    };
    security-daily = scan "daily";
    security-weekly = scan "weekly";

    # Queue a first run without delaying boot or activation.
    security-initial = {
      description = "Queue initial security audit";
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionPathExists = "!/var/lib/security-reports/initial";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.systemd}/bin/systemctl --no-block start security-weekly.service";
      };
    };
    "security-failed@" = {
      description = "Alert the desktop about failure of %i";
      unitConfig = {
        ConditionPathExists = "/run/user/${toString user.uid}/bus";
        StartLimitIntervalSec = "12h";
        StartLimitBurst = 1;
      };
      environment.DBUS_SESSION_BUS_ADDRESS = "unix:path=/run/user/${toString user.uid}/bus";
      serviceConfig = {
        Type = "oneshot";
        User = primaryUser;
        ExecCondition = "${needsAlert} %i";
        ExecStart = ''${pkgs.libnotify}/bin/notify-send -u critical "Security check failed" "Inspect %i in the system journal."'';
      };
    };
  };
}
