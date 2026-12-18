#!/usr/bin/env python3
"""Read or change PYITE's host settings file (/etc/pyite/settings.yaml); run by scripts/install.sh.

    pyite-settings.py <file>                  print the settings that matter
    pyite-settings.py <file> srl on|off       include SR Linux, or leave it out (kinds_off: [srl])
    pyite-settings.py <file> size S|M|L|XL|XXL record this machine's size (docs/MACHINE_SIZES.md)
    pyite-settings.py <file> rerun <command>  record how to rerun the installer (vm/up.sh, up.ps1): the UI
                                              names it as the way to put SR Linux back on an FRR-only install
"""
import sys

import yaml

HEADER = "# PYITE host settings (scripts/install.sh writes this)\n"
SIZES = {"S": 8, "M": 16, "L": 24, "XL": 48, "XXL": 64}   # VM memory, GB (labctl/pyite/resources.py)


def mem_mb() -> int | None:
    try:
        for line in open("/proc/meminfo"):
            if line.startswith("MemTotal:"):
                return int(line.split()[1]) // 1024
    except OSError:
        pass
    return None


def main() -> int:
    path, args = sys.argv[1], sys.argv[2:]
    try:
        s = yaml.safe_load(open(path)) or {}
    except FileNotFoundError:
        s = {}
    off = set(s.get("kinds_off") or [])
    if args and args[0] == "rerun":
        cmd = " ".join(args[1:]).strip()
        if s.get("rerun") != cmd:
            if cmd:
                s["rerun"] = cmd
            else:
                s.pop("rerun", None)
            with open(path, "w") as f:
                f.write(HEADER)
                if s:
                    yaml.safe_dump(s, f, sort_keys=True)
        return 0
    if args and args[0] == "size":
        size = args[1].upper() if len(args) > 1 else ""
        if size not in SIZES:
            print(f"size must be one of {', '.join(SIZES)}", file=sys.stderr)
            return 2
        mem = mem_mb()
        if mem and SIZES[size] * 1024 * 0.9 > mem:
            print(f"size {size} wants {SIZES[size]} GB of memory, and this machine has {mem / 1024:.1f} GB: "
                  "pick a smaller size (or give the VM more memory first)", file=sys.stderr)
            return 3
        s["size"] = size
        args = []
        with open(path, "w") as f:
            f.write(HEADER)
            yaml.safe_dump(s, f, sort_keys=True)
    if args:
        kind, state = args
        if state not in ("on", "off"):
            print("state must be on or off", file=sys.stderr)
            return 2
        (off.discard if state == "on" else off.add)(kind)
        if off:
            s["kinds_off"] = sorted(off)
        else:
            s.pop("kinds_off", None)
        with open(path, "w") as f:
            f.write(HEADER)
            if s:
                yaml.safe_dump(s, f, sort_keys=True)
    print("SR Linux:", "left out (FRR only)" if "srl" in off else "included")
    print("Size:", s.get("size") or "not recorded (read from this machine's memory)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
