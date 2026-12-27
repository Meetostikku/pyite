# Ticket 3: a test delay left on pop2's end of branch 1's tunnel. Remove it (the distance on eth1 stays).
tc qdisc del dev wg-br1 root 2>/dev/null || true
