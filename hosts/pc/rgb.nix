{
  bubblewrap,
  coreutils,
  curl,
  gnugrep,
  jq,
  openrgb,
  writeShellApplication,
}:
let
  # OpenRGB probes other controllers even when --device selects just one.
  # Expose only the Polychrome HID node. No Corsair, I2C, or SDK access.
  board = writeShellApplication {
    name = "pc-asrock-rgb";
    inheritPath = false;
    runtimeInputs = [
      bubblewrap
      coreutils
      gnugrep
    ];
    text = ''
      case "''${1:-}" in
        off) mode=Off; color=() ;;
        on)  mode=Static; color=(--color 001919) ;;
        *) exit 2 ;;
      esac

      nodes=()
      for hid in /sys/class/hidraw/hidraw*; do
        if grep -qx 'HID_ID=0003:000026CE:000001A2' "$hid/device/uevent"; then
          nodes+=("/dev/''${hid##*/}")
        fi
      done
      if (( ''${#nodes[@]} != 1 )) || [[ ! -c ''${nodes[0]} ]]; then
        echo "Expected one ASRock Polychrome USB controller." >&2
        exit 1
      fi

      asrock() {
        timeout -k 2s 12s bwrap --unshare-all --die-with-parent --cap-drop ALL --clearenv \
          --ro-bind /nix/store /nix/store --ro-bind /sys /sys \
          --ro-bind /run/udev/data /run/udev/data --proc /proc --dev /dev \
          --dev-bind "''${nodes[0]}" "''${nodes[0]}" \
          --tmpfs /tmp --setenv HOME /tmp --chdir /tmp \
          ${openrgb}/bin/openrgb --noautoconnect "$@"
      }

      board="ASRock X670E Steel Legend"
      if ! result=$(asrock --device "$board" --mode "$mode" "''${color[@]}"); then
        echo "$result" >&2
        exit 1
      fi
      state=$(asrock --list-devices)
      if [[ "$state" != *"$board"* || "$state" != *"[$mode]"* ]]; then
        echo "Could not verify ASRock lighting mode $mode. $state" >&2
        exit 1
      fi
      echo "$board RGB mode is $mode."
    '';
  };
in
writeShellApplication {
  name = "pc-rgb";
  runtimeInputs = [
    curl
    jq
  ];
  text = ''
    # H150i LCD levels are codes. 1 means off and 4 is the lowest lit level.
    case "''${1:-}" in
      off) brightness=0;  profile=off;    lcd=1 ;;
      on)  brightness=10; profile=static; lcd=4 ;;
      *) echo "Usage: pc-rgb off|on (on uses dim lighting)"; exit 2 ;;
    esac
    if [[ $(< /sys/class/dmi/id/board_name) != "X670E Steel Legend" ]]; then
      echo "This command is for the X670E Steel Legend PC." >&2
      exit 1
    fi

    api=http://127.0.0.1:27003/api
    request=(curl -qfsS --noproxy '*' --max-time 5)
    post() {
      "''${request[@]}" -H 'Content-Type: application/json' --data "$2" "$api/$1" |
        jq -e '.code == 200 and .status == 1' >/dev/null
    }
    corsair() {
      local id
      id=$("''${request[@]}" "$api/devices/" | jq -er '
        [.devices | to_entries[] | select(.value.Product == "iCUE COMMANDER Core")]
        | select(length == 1) | .[0].key | select(test("^[a-zA-Z0-9]+$"))
      ') || return 1

      # The slider alone reported zero while the fans were still lit.
      post brightness/gradual "{\"deviceId\":\"$id\",\"brightness\":$brightness}" || return 1
      post color "{\"deviceId\":\"$id\",\"channelId\":-1,\"profile\":\"$profile\"}" || return 1
      post lcd/brightness "{\"deviceId\":\"$id\",\"channelId\":0,\"brightness\":$lcd}" || return 1
      "''${request[@]}" "$api/devices/" | jq -e --arg id "$id" --arg profile "$profile" \
        --argjson brightness "$brightness" --argjson lcd "$lcd" '
        .devices[$id].GetDevice as $cc | $cc.DeviceProfile as $saved |
        $saved.BrightnessSlider == $brightness and $saved.LCDBrightness == $lcd and
        ($cc.rgbDevices | length > 0) and all($cc.rgbDevices[];
          .rgb == $profile and $saved.RGBProfiles[.channelId | tostring] == $profile)
      ' >/dev/null
    }

    status=0
    if corsair; then
      echo "Corsair fan, pump and LCD lighting set to $1."
    else
      echo "Could not set or verify the Commander Core lighting." >&2
      status=1
    fi
    # Only the motherboard requires root. Leave OpenLinkHub running as usual.
    sudo -- ${board}/bin/pc-asrock-rgb "$1" || status=1
    exit "$status"
  '';
}
