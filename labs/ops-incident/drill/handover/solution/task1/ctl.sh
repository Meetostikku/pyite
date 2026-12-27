# Task 1: hand command to jo with the state, the open questions and the roles
. /usr/local/lib/sol-lib.sh
gitea
step "handover task1: start"
inc show | grep -q "I'm now the incident commander" && exit 0
inc say "$(printf '/handover @jo\nState: SEV-2. Customers behind isp1 could not load the shop; mitigated by draining edge1 (all traffic through edge2); both customer probes clean since.\nOpen questions: is CHG-1014 (edge1, deployed in today'"'"'s window) the cause? When do we restore edge1?\nRoles: commander jo (from now), operations lead sam, communications lead and scribe: me.')" || exit 1
bots; step "handover task1: waiting for jo to take command"; c1() { inc show | grep -q "I'm now the incident commander"; }; waitfor "jo to take command" 60 c1
step "handover task1: done"
