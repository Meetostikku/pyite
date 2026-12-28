#!/bin/bash
# Reference solution, task 3: rehearse CHG-1014 (its merge commit) on edge1 with main's checks; the post-check or
# the trigger fires from cust1, and netops-deploy puts main's configuration back. Safe to run twice.
echo "solution: pm-review-actions, task 3/3 (ctl.sh on ctl)"
set -euo pipefail
cd /root/network && git pull -q
m=$(git log --format='%H %s' | awk '/Merge pull request .CHG-1014/ {print $1; exit}')
# a rehearsal whose trigger fires exits 3: that is the result this task wants
netops-deploy edge1 --ref "$m" --rehearse --ticket CHG-1014 || [ $? = 3 ]
check-rehearsal | tee /dev/stderr | grep -q "^correct"
