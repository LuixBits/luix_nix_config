---
name: fix-mic
description: "Diagnose and recover Luix’s missing, silent or intermittent microphone on NixOS. Use for 'my mic is gone again', Samson Q9U or Wave:3 failures, and EasyEffects or OBS losing mic signal."
---

# Fix Mic

Luix has already tried changing USB ports, cables, the dock path and a
full power cycle. **Skip port changes and replug advice.** On 2026-12-20
the Q9U reappeared for about 12 seconds and vanished again. Treat a brief
return as ongoing failure.

Read `~/luix_nix_config/home/modules/audio/README.md` and the repo's
`AGENTS.md` before troubleshooting. Run the following from this skill
directory in Luix's live session. The default check is passive.

```sh
bash scripts/status.sh
```

If the sandbox hides processes or denies the user bus, repeat the check
with host access. Treat timeouts and missing permissions as unknown.
Use current names and IDs. Compare the configured source with the physical
input actually linked through EasyEffects to the intended app.

## Follow the first broken link

1. **USB or ALSA missing.** Look for `17a0:0243` (Samson Q9U) or
   `0fd9:0070` (Elgato Wave:3). Correlate the last identified device's port
   with disconnects, descriptor errors and xHCI events, including the
   previous boot after a reboot. A latency change or audio restart cannot
   recover an absent USB device. Avoid resets, port power toggles and
   controller rebinding. Earlier attempts blocked in the kernel. Shared
   controllers have affected the TS4 and Corsair cooling.
2. **Device present, audio manager blocked.** Check thread wait channels,
   fresh USB timeouts and service counters. If WirePlumber is blocked in
   a Q9U probe, leave it running. For lost playback, consult the guide's
   Q9U-only runtime exclusion before considering a restart. Restoring
   other audio still leaves the mic unresolved.
3. **Wave:3 connected, capture stalled.** Check the two ALSA snapshots.
   If `RUNNING` persists with frozen `hw_ptr` and `tstamp` during active
   capture, confirm the stall and follow the guide's Wave:3 source-only
   suspend/resume procedure. Advancing counters or an idle device call
   for a different diagnosis.
4. **Stable mic, missing route.** Start only a required inactive service.
   With working raw signal, inspect mute, the selected physical input and
   the app's actual source. Restore the intended link when authorized.
   Preserve other streams, defaults, gain and bypass. OBS can have two
   identically named input pairs. Identify Mic/Aux by graph ID and leave
   Desktop Audio alone. If EasyEffects drops its upstream links after idle,
   check `[EffectsPipelines] inactivityTimerEnable=false` in
   `~/.config/easyeffects/db/easyeffectsrc`. The guide covers the targeted
   EasyEffects restart, OBS relinking and Wave:3-only reopen procedure.
5. **Fallback needed.** Prefer an attached Wave:3. The webcam and Fractal
   headset have produced zeros despite being listed and unmuted. Verify
   signal first. Confirm a different live mic is wanted before routing it
   into an app. Keep a fallback separate from Q9U recovery.

## Verify

Observe the route passively over at least 40 seconds first if it has
vanished after idle. A capture client can wake the pipeline. Then, when
mic testing is in scope, run the relevant short level checks. They save
no audio and link only to a temporary meter.

```sh
python3 scripts/level.py q9u
python3 scripts/level.py effects
```

Other targets are `wave3`, `fractal` and `obsbot`. EasyEffects can redirect
ordinary targeted recordings. The meter checks the actual PipeWire links.
Recheck USB, ALSA and the intended app after the meter exits. Report
signal and duration separately from audible speech and long-term stability.
Confirm audible speech with Luix before calling it fixed. Record verified
recovery steps in the repo's audio guide and `AGENTS.md`.
