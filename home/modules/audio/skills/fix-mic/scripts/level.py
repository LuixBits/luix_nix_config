#!/usr/bin/env python3
"""Measure three seconds on one verified PipeWire source without saving audio."""

import argparse
import array
import json
import math
import os
import re
import subprocess
import time


SOURCES = {
    "q9u": r"alsa_input\.usb-Samson_.*Q9U.*",
    "wave3": r"alsa_input\.usb-Elgato_.*Wave.?3.*",
    "obsbot": r"alsa_input\.usb-Remo_.*OBSBOT_Tiny_2.*",
    "fractal": r"alsa_input\.usb-Fractal_.*Scape_Dongle.*",
    "effects": r"easyeffects_source",
}


def run(*args):
    return subprocess.check_output(["timeout", "-k", "1", "3", *args], text=True)


def source_ports(target):
    ports = {}
    for port in run("pw-link", "-o").splitlines():
        name, _, channel = port.strip().rpartition(":capture_")
        if re.fullmatch(SOURCES[target], name, re.IGNORECASE):
            ports.setdefault(name, []).append(channel)
    if len(ports) != 1:
        raise SystemExit(f"{target}: found {len(ports)} matching sources. No test started.")
    name, channels = ports.popitem()
    if sorted(channels) not in (["MONO"], ["FL", "FR"]):
        raise SystemExit(f"Unsupported channel layout for {name}: {channels}")
    return name, channels


def verify_links(source, tag, count):
    graph = json.loads(run("pw-dump"))
    names = {n["id"]: n["info"]["props"].get("node.name")
             for n in graph if n["type"].endswith(":Node")}
    links = [n["info"] for n in graph if n["type"].endswith(":Link")
             and names.get(n["info"]["input-node-id"]) == tag]
    if len(links) != count or any(
        names.get(link["output-node-id"]) != source or link["state"] != "active"
        for link in links
    ):
        raise SystemExit("Meter route is inactive or changed. Discarding the measurement.")


def measure(target):
    source, channels = source_ports(target)
    tag = f"mic-level-{os.getpid()}"
    rate = 16000 if target == "fractal" else 48000
    count = len(channels)
    # EasyEffects can intercept a named target. Connect only to our own meter.
    command = [
        "timeout", "-k", "1", "10", "pw-record", "--raw", "--target", "0",
        "--rate", str(rate), "--channels", str(count), "--format", "s16",
        "-P", f'{{ node.name = "{tag}" node.autoconnect = false node.dont-reconnect = true }}',
        "-",
    ]
    with subprocess.Popen(command, stdout=subprocess.PIPE) as meter:
        try:
            for _ in range(20):
                inputs = run("pw-link", "-i").splitlines()
                if all(f"{tag}:input_{channel}" in inputs for channel in channels):
                    break
                if meter.poll() is not None:
                    raise SystemExit("Meter exited before it was ready.")
                time.sleep(0.05)
            else:
                raise SystemExit("Meter ports unavailable.")
            for channel in channels:
                run("pw-link", f"{source}:capture_{channel}", f"{tag}:input_{channel}")
            samples = array.array("h", meter.stdout.read(3 * rate * count * 2))
            if len(samples) != 3 * rate * count:
                raise SystemExit("Incomplete capture. Check USB and PipeWire for errors.")
            verify_links(source, tag, count)
        finally:
            if meter.poll() is None:
                meter.terminate()
    print(f"{source} at {rate} Hz, {count} channel(s)")
    for second in range(3):
        block = samples[second * rate * count : (second + 1) * rate * count]
        peak = max(map(abs, block))
        level = f"{20 * math.log10(peak / 32768):.1f} dBFS" if peak else "digital silence"
        print(f"Second {second+1}: {sum(s != 0 for s in block)}/{len(block)} nonzero, {level}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=SOURCES)
    try:
        measure(parser.parse_args().target)
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        raise SystemExit(f"Check failed: {error}")
