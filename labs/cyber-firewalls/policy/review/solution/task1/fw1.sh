# Take over the migrated rule base (once), then write the review record: one line per finding, with the
# rule's handle as it is in /root/review/month.json
[ -s /root/review/month.json ] || sh /root/review/takeover.sh
m=/root/review/month.json
h() { jq -r --arg c "$1" ".nftables[] | .rule? // empty | select(.chain == \$c) | select($2) | .handle" $m | head -1; }
cat > /root/review/record.txt <<REC
handle;chain;finding;action;owner;note
$(h outside_to_dmz '(.comment // "") | test("TKT-311")');outside_to_dmz;shadowed;remove;netops;never matched: the accept above it takes all of TCP 443; TKT-311 closed in 2024
$(h outside_to_dmz 'any(.expr[]; .match?.right == 8080)');outside_to_dmz;undocumented;remove;nobody;no comment, not in the flow inventory, web has no service on TCP 8080; it accepted 260 scans
$(h dmz_to_servers '(.comment // "") | test("sql2")');dmz_to_servers;stale;remove;dba team;zero hits; sql2 decommissioned in June 2025
$(h staff_to_outside '(.comment // "") | test("every port")');staff_to_outside;too-broad;remove;it-helpdesk;65535 ports for a 2023 roll-out; staff need TCP 443 and ping
$(h staff_to_servers '(.comment // "") | test("maintenance")');staff_to_servers;shadowed;remove;app team;never matched: the TCP 443 accept above it; the window ended in March 2025
$(h guest_to_outside '(.comment // "") | test("guest HTTPS")');guest_to_outside;redundant;remove;facilities;the web_services rule above already accepts TCP 443
$(h servers_to_outside '(.comment // "") | test("j.smith")');servers_to_outside;stale;remove;payroll;zero hits; owner left in 2024; payroll uses HTTPS now
$(h servers_to_outside '(.comment // "") | test("yearly")');servers_to_outside;stale;keep;records team;zero hits in November, but it runs every 1 January; documented
$(h mgmt_to_dmz 'any(.expr[]; .match?.right == 161)');mgmt_to_dmz;undocumented;change;ops;SNMP polling from log1, 8640 hits; keep, and add the comment
$(h mgmt_to_servers '(.comment // "") | test("log1 SSH")');mgmt_to_servers;redundant;remove;ops;admin_access above already accepts log1 on TCP 22
$(h forward '(.comment // "") | test("TKT-118")');forward;too-broad;remove;nobody;any source, any port to the server network, before the zone map; TKT-118 closed in 2023
REC
cat /root/review/record.txt
