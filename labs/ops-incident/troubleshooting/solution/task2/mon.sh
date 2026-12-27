# Ticket 2: status-sync on mon turns a ticket's /status comments into the page's announcements, but its list of
# states has no "resolved", so the final update of every incident stays off the page. Add it, restart status-sync
# (a running program keeps the code it started with), and wait for the page and statuspage's confirmation in
# INC #2. Safe to run twice.
echo "solution: ticket 2: start"
f=/usr/local/bin/status-sync
grep -q '"resolved":' $f || sed -i 's/"monitoring": "warning"}/"monitoring": "warning", "resolved": "operational"}/' $f
grep -q '"resolved": "operational"' $f || { echo "solution: ticket 2: the edit of $f did not apply"; exit 1; }
for p in $(pgrep -f 'python3 /usr/local/bin/status-syn[c]'); do kill "$p"; done
sleep 1
setsid sh -c 'exec /usr/local/bin/status-sync >>/var/log/status-sync.log 2>&1' </dev/null >/dev/null 2>&1 &
for i in $(seq 30); do grep -q '"Resolved:' /etc/gatus/announcements.yaml && break; sleep 2; done
grep -q '"Resolved:' /etc/gatus/announcements.yaml || { echo "solution: ticket 2: no resolved announcement after 60 s (tail /var/log/status-sync.log)"; exit 1; }
echo "solution: ticket 2: done"
