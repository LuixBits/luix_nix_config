#!/usr/bin/env bash
# Passive checks only. One blocked command should not hide the other layers.
set -uo pipefail
status=0
check() {
  local rc
  timeout -k 1s 5s "$@" || {
    rc=$?
    printf 'Incomplete check (%s, exit %s)\n' "$1" "$rc" >&2
    return "$rc"
  }
}

date -Is
check cat /proc/asound/cards || status=1
events='Samson|Wave.?3|17a0|0fd9.*0070|usb.*(disconnect|descriptor read|cannot set|failed|error -|unable to enumerate|disabled by hub)|xhci.*(timeout|error|warn|not responding|HC died)|blocked for more'
check journalctl -k -b --no-pager --case-sensitive=no --grep "$events" -n 45 || status=1
check systemctl --user show pipewire pipewire-pulse wireplumber easyeffects \
  -p Id -p ActiveState -p MainPID -p NRestarts || status=1
check ps -eLo pid,tid,state,wchan:36,comm |
  awk 'NR==1 || $3=="D" || $4~/usb|xhci/ || $5~/wireplumber|pipewire|easyeffects/' || status=1

printf '\nUSB audio candidates\n'
check lsusb | awk '/17a0:0243|0fd9:0070|3564:fef8|36bc:0001/ {print}' || status=1
check wpctl status -n | sed -n '/^Audio$/,/^Video$/p; /Default Configured Devices/,$p' || status=1
printf '\nLive mic links\n'
check pw-link -l | awk '/^[^[:space:]]/ {show = /^alsa_input|^easyeffects_source:capture/}
  show {print}' || status=1

wave_status=/proc/asound/Wave3/pcm0c/sub0/status
if [[ -r "$wave_status" ]]; then
  printf '\nWave:3 ALSA capture snapshots, one second apart\n'
  for sample in 1 2; do
    if [[ $sample == 2 ]]; then sleep 1; fi
    check awk '/^(state:|closed|tstamp|hw_ptr)/' "$wave_status" || status=1
  done
fi
exit "$status"
