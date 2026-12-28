# Task 2: carry out CHG-0470, snapshot again, and diff the two snapshots
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
cat > /root/ntest/diff.py <<'PY'
"""diff.py: what changed between two snapshots, one line per changed piece of state.

  python3 diff.py before after
"""
import json
import sys
from pathlib import Path


def load(name):
    return json.loads((Path("/root/ntest/snapshots") / f"{name}.json").read_text())


def differences(before, after):
    """Every (router, section, key) whose value differs, with the value before and after (None: not there)."""
    out = []
    for router in sorted(set(before) | set(after)):
        for section in sorted(set(before.get(router, {})) | set(after.get(router, {}))):
            old, new = before.get(router, {}).get(section, {}), after.get(router, {}).get(section, {})
            for key in sorted(set(old) | set(new)):
                if old.get(key) != new.get(key):
                    out.append((router, section, key, old.get(key), new.get(key)))
    return out


if __name__ == "__main__":
    for router, section, key, old, new in differences(load(sys.argv[1]), load(sys.argv[2])):
        print(f"{router} {section} {key}: {old or '-'} -> {new or '-'}")
PY
ntest-wait
cd /root/ntest && python3 change.py CHG-0470
ntest-settle prod --up
python3 state.py after && python3 diff.py before after
}
solution </dev/null
