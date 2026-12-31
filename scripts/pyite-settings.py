#!/usr/bin/env python3
"""Read or change PYITE's host settings file (/etc/pyite/settings.yaml); run by scripts/install.sh.

    pyite-settings.py <file>                  print the settings that matter
    pyite-settings.py <file> srl on|off       include SR Linux, or leave it out (kinds_off: [srl])
    pyite-settings.py <file> size S|M|L|XL|XXL record this machine's size (docs/MACHINE_SIZES.md)
    pyite-settings.py <file> vm on|off        include guest-VM nodes, or leave them out (kinds_off: [vm])
    pyite-settings.py <file> sets [--areas A,B] [--add A,B] [--drop A,B]
                                              choose image sets (images.yaml sets:, Gitea #1487): --areas names
                                              every set to have (or all), --add puts sets back, --drop leaves
                                              them out; SR Linux and guest VMs stay in kinds_off
    pyite-settings.py <file> plan             what install.sh builds and pulls for these settings:
                                              "build <name> <context hash> <prebuilt ref or ->" and
                                              "pull <image> <digest>" lines (prebuilt.yaml: the release's
                                              prebuilt images, used when the context hash matches)
    pyite-settings.py <file> helper [on|off]  the root helper (ADR-0022, root_helper:): print it, or turn it on or off
    pyite-settings.py <file> rerun <command>  record how to rerun the installer (vm/up.sh, up.ps1): the UI
                                              names it as the way to put SR Linux back on an FRR-only install
"""
import sys
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "labctl"))
from pyite import imagesets  # noqa: E402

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


def write(path, s) -> None:
    with open(path, "w") as f:
        f.write(HEADER)
        if s:
            yaml.safe_dump(s, f, sort_keys=True)


def sets_cmd(path, s, args) -> int:
    opts = {"--areas": None, "--add": (), "--drop": ()}
    it = iter(args)
    for a in it:
        key, _, val = a.partition("=")
        if key not in opts:
            print(f"unknown option: {a} (use --areas, --add or --drop)", file=sys.stderr)
            return 2
        opts[key] = val or next(it, "")
    spec = imagesets.load()
    try:
        new = imagesets.choose(s, spec, opts["--areas"], opts["--add"], opts["--drop"])
    except imagesets.SetError as e:
        print(e, file=sys.stderr)
        return 2
    if new != s:
        write(path, new)
    return 0


def plan_cmd(s) -> int:
    spec = imagesets.load()
    p = imagesets.plan(spec, imagesets.sets_off(s, spec), {str(k) for k in s.get("kinds_off") or []})
    pre, memo = imagesets.load_prebuilt(), {}
    for b in p["build"]:
        ctx = imagesets.context_hash(imagesets.REPO, b, memo)
        print("build", b, ctx, imagesets.prebuilt_ref(pre, b, ctx) or "-")
    for img, digest in p["pull"]:
        print("pull", img, digest)
    return 0


def main() -> int:
    path, args = sys.argv[1], sys.argv[2:]
    try:
        s = yaml.safe_load(open(path)) or {}
    except FileNotFoundError:
        s = {}
    off = set(s.get("kinds_off") or [])
    if args and args[0] == "plan":
        return plan_cmd(s)
    if args and args[0] == "sets":
        return sets_cmd(path, s, args[1:])
    if args and args[0] == "helper":
        if len(args) > 1:
            if args[1] not in ("on", "off"):
                print("state must be on or off", file=sys.stderr)
                return 2
            if args[1] == "on":
                s["root_helper"] = "on"
            else:
                s.pop("root_helper", None)
            with open(path, "w") as f:
                f.write(HEADER)
                if s:
                    yaml.safe_dump(s, f, sort_keys=True)
            return 0
        print("on" if s.get("root_helper") == "on" else "off")
        return 0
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
    print("Guest-VM nodes:", "left out" if "vm" in off else "included")
    print("Root helper:", "on (the web UI runs as pyite-ui, ADR-0022)" if s.get("root_helper") == "on" else "off")
    spec = imagesets.load()
    sets_off = imagesets.sets_off(s, spec)
    print("Image sets:", "all" if not sets_off else f"{len(spec['sets']) - len(sets_off)} of {len(spec['sets'])}")
    if sets_off:
        print("\n".join(imagesets.describe(spec, sets_off)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
