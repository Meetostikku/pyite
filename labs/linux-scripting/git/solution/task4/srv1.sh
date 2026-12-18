# a new script on its own branch, then merged into main
cd /root/adminscripts
git switch -q add-uptime 2>/dev/null || git switch -q -c add-uptime
printf '#!/bin/sh\n# uptime-report: how long the server has run, and its load\nuptime\n' > uptime-report
chmod 755 uptime-report
git add uptime-report
git diff --cached --quiet || git commit -q -m "Add uptime-report"
git switch -q main
git merge -q add-uptime
