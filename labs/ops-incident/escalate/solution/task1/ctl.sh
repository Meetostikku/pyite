# Task 1: once the replay has handed the incident over, record the residual risk: since the drain every customer
# depends on one path (edge2 and isp2), with nothing left to drain to. Already recorded: nothing to do.
. /usr/local/lib/sol-lib.sh
gitea
step "task1: start"
c1() { [ -s /var/lib/pyite/replay.json ]; }; waitfor "the replay of the incident's first minutes" 100 c1
inc show | grep -qE '^[0-9T:-]{19}Z residual risk' && exit 0
inc tl "residual risk: since the drain every customer reaches the shop through one path, edge2 and its circuit to isp2. If edge2, the circuit or isp2 fails, the shop is down for everyone and there is no other path to drain to until edge1 is fixed. Both customer probes clean now." || exit 1
step "task1: done"
