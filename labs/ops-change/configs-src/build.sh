#!/bin/bash
# build.sh [window|troubleshooting|canary]...: write a lab's configs/ from its sources here (default: all three).
# `labctl clab <lab> --write` keeps one bind per node, so the files a node needs (the team's tools, the repositories'
# first contents, the tickets, the test keys, the colleagues' rules, the NetBox fixture) are embedded into its init
# script by assemble.py. Edit the sources here, never configs/ (it is written over), then run this script.
# troubleshooting/ is the series' sources with chg-troubleshooting's faults, history and tickets: a change to window/
# that the troubleshooting lab shares must be made in both.
# canary/ is the series' sources for chg-canary: the network clean (no OPS-311 shutdown on edge2), and its own two
# change requests (CHG-1020, CHG-1021) instead of the series' history.
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
for lab in "${@:-window troubleshooting canary}"; do for l in $lab; do
  C="$D/../$l/configs"
  rm -rf "$C"; mkdir -p "$C"; cp -R "$D/$l/." "$C/"
  python3 "$D/assemble.py" "$C"
  rm -rf "$C"/{tools,network,tracker,tracker-seed,keys} "$C"/bots.yaml "$C"/copperleaf-netbox.yml
  bash -n "$C/ctl.sh"; bash -n "$C/git.sh"; sh -n "$C/router-init.sh"; bash -n "$C/web.sh"
  echo "built $l/configs"
done; done
