#!/usr/bin/env python3
"""System screen readings and small, explicit user settings."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys


def run(*args):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=2, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return ""


def volume(kind):
    raw = run("pactl", f"get-{kind}-volume", f"@DEFAULT_{kind.upper()}@")
    match = re.search(r"(\d+)%", raw)
    muted = run("pactl", f"get-{kind}-mute", f"@DEFAULT_{kind.upper()}@").endswith("yes")
    return int(match.group(1)) if match else 0, muted


def status():
    uptime = 0
    try:
        uptime = int(float(Path('/proc/uptime').read_text().split()[0]))
    except (OSError, ValueError, IndexError):
        pass
    sink = run('pactl', 'get-default-sink')
    sink_rows = run('pactl', 'list', 'short', 'sinks').splitlines()
    output_active = any(len(row.split('\t')) >= 5 and row.split('\t')[1] == sink
                        and row.split('\t')[4] == 'RUNNING' for row in sink_rows)
    mic_pct, mic_muted = volume('source')
    source_outputs = run('pactl', 'list', 'short', 'source-outputs').splitlines()
    backlights = list(Path('/sys/class/backlight').glob('*'))
    brightness = None
    if backlights and shutil.which('brightnessctl'):
        try:
            current = int((backlights[0] / 'brightness').read_text())
            maximum = int((backlights[0] / 'max_brightness').read_text())
            brightness = round(100 * current / maximum) if maximum else None
        except (OSError, ValueError):
            pass
    connectivity = run('nmcli', '-t', '-f', 'CONNECTIVITY', 'general').lower()
    print(json.dumps({
        'uptime': uptime,
        'connectivity': connectivity or 'unknown',
        'outputActive': output_active,
        'micActive': bool(source_outputs),
        'micPct': mic_pct,
        'micMuted': mic_muted,
        'brightness': brightness,
    }), flush=True)


def main():
    if len(sys.argv) == 1 or sys.argv[1] == 'status':
        status()
    elif len(sys.argv) == 3 and sys.argv[1] in ('mic', 'brightness'):
        try:
            value = max(0, min(100, int(sys.argv[2])))
        except ValueError:
            sys.exit(2)
        if sys.argv[1] == 'mic':
            subprocess.run(['pactl', 'set-source-volume', '@DEFAULT_SOURCE@', f'{value}%'], check=True)
        elif list(Path('/sys/class/backlight').glob('*')) and shutil.which('brightnessctl'):
            subprocess.run(['brightnessctl', '-d', next(Path('/sys/class/backlight').glob('*')).name, 'set', f'{value}%'], check=True)
    elif len(sys.argv) == 2 and sys.argv[1] == 'mic-toggle':
        subprocess.run(['pactl', 'set-source-mute', '@DEFAULT_SOURCE@', 'toggle'], check=True)
    else:
        sys.exit(2)


if __name__ == '__main__':
    main()
