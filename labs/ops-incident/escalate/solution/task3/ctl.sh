# Task 3: wait until both customers' probes fail (isp2's trouble), then raise the severity to SEV-1 and record why
. /usr/local/lib/sol-lib.sh
gitea
step "task3: start"
inc show | grep -qE '^[0-9T:-]{19}Z severity raised to SEV-1' && exit 0
both() { [ "$(curl -s --max-time 20 --retry 3 --get --data-urlencode 'query=count(min_over_time(ops_probe_success{target="shop"}[1m]) == 0)' \
  http://mon:9090/api/v1/query | jq -r '.data.result[0].value[1] // 0')" = 2 ]; }
step "task3: waiting for both customers' probes to fail"; waitfor "both customers' probes to fail" 90 both
inc sev SEV-1 || exit 1
inc tl "severity raised to SEV-1: both customer probes fail now (cust1 and cust2), so the shop doesn't load for any customer; the one path left, edge2 and isp2, is failing." || exit 1
step "task3: done"
