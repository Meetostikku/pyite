# Task 7: the rollback finished (and edge1 restored if the deploy left it drained); isp1's path checked from cust1;
# then the exit criteria in the ticket
. /usr/local/lib/sol-lib.sh
# this script's own budget: a host node's solution has 420 s under the lab tests (labctl HOST_APPLY_TIMEOUT_TEST), and
# on a busy machine sam's scripted answers and the soak have taken longer than sol-lib's 100 s (#1963)
SOL_END=$((SECONDS + 380))
gitea
step "task7: start"
rolled() { inc show | grep -qE '^(Rolled back|The rollback did not finish): CHG-1014'; }
restored() { inc show | grep -qE '^(Done|That did not work): restore edge1'; }
drained() { ssh -n edge1 'show running-config' | grep -qE 'graceful-shutdown|max-metric'; }
waitfor "sam's answer to the rollback (task 6)" 240 rolled
if drained && ! inc show | grep -q '^/sam restore edge1'; then inc say '/sam restore edge1' || exit 1; fi
if drained; then waitfor "sam's answer to the restore" 60 restored; fi
c1() { [ "$(curl -s --max-time 20 --retry 3 --get --data-urlencode 'query=min_over_time(ops_probe_success{target="shop",customer="cust1"}[30s])' \
  http://mon:9090/api/v1/query | jq -r '.data.result[0].value[1] // 0')" = 1 ]; }
waitfor "cust1 to load the shop for 30 s through isp1" 60 c1
inc show | grep -qE '^[0-9T:-]{19}Z isp1 path restored' || inc tl "isp1 path restored: CHG-1014 rolled back through the pipeline and deployed, edge1 no longer drained; cust1 loads the shop again. cust2 (isp2's customer) still fails while isp2's trouble lasts." || exit 1
inc show | grep -q '^Exit criteria:' || inc say "$(printf 'Exit criteria:\n- both customer probes (cust1 and cust2) load the shop at every probe for 60 seconds in a row\n- edge1 back in service: CHG-1014 rolled back on main and on edge1, edge1 not drained\n- isp2 confirms its fault is fixed (dana)')" || exit 1
# isp2's trouble is isp2's, not ours: the soak in task 8 can only start once cust2 loads the shop again. On a fast run
# tasks 3-7 finish while isp2's last cycle still lasts (#1903), so the rest of this script's budget waits for cust2
c2() { [ "$(curl -s --max-time 20 --retry 3 --get --data-urlencode 'query=min_over_time(ops_probe_success{target="shop",customer="cust2"}[30s])' \
  http://mon:9090/api/v1/query | jq -r '.data.result[0].value[1] // 0')" = 1 ]; }
softwait "cust2 to load the shop for 30 s (isp2 stable again)" 100 c2
step "task7: done"
