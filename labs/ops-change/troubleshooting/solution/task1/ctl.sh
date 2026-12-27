# Ticket 1 (OPS-420): sam's answer on OPS-420 and the drain's state on CHG-1010
set -euo pipefail
echo "solution: chg-troubleshooting task1: Ticket 1 (OPS-420): sam's answer on OPS-420 and the drain's state on CHG-1010"
for i in $(seq 180); do [ -s ~/.config/gitea/token ] && break; sleep 1; done
[ -s ~/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
o=$(chg number OPS-420); c=$(chg number CHG-1010)
[ -n "$o" ] && [ -n "$c" ] || { echo "solution: no OPS-420 or CHG-1010 in ops/tracker"; exit 1; }
chg comment "$c" "Drain checked before tonight's window: core2 is drained (max-metric router-lsa administrative), no other router is, as the plan says. edge2 reaches web1's LAN over the edge link now (OPS-420)." >/dev/null
chg comment "$o" "Looked at it: the drain wasn't where CHG-1010's plan puts it, so core2 still carried transit traffic. Fixed by hand, as a drain is set: core2 drained, nothing else drained. Your traceroute from cust2 to web1 now goes edge2, edge1, core1. Noted on CHG-1010; it's ready for your go." >/dev/null
