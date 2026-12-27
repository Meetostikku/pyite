# Task 1 (and the roles of task 2): wait for the outage, read when cust1 first failed from Prometheus (the first
# failure after it had worked: the lab's own start doesn't count), and declare
# the incident as the form would: SEV-2 (one customer probe fails), exit criteria, you commander, sam operations lead.
# Already declared (an open incident): nothing to do.
. /usr/local/lib/sol-lib.sh
gitea
step "declare task1: start"
[ -n "$(inc list | grep '\[open\]')" ] && exit 0
# the first failed probe after a success (Prometheus, the last hour, 5 s steps): empty until the outage starts
first_fail() {
  local end; end=$(date +%s)
  curl -s --max-time 20 --retry 3 --get --data-urlencode 'query=ops_probe_success{target="shop",customer="cust1"}' --data-urlencode "start=$((end-3600))" \
    --data-urlencode "end=$end" --data-urlencode step=5 http://mon:9090/api/v1/query_range |
    jq -r '.data.result[0].values as $v | [range(1; $v | length) | select($v[.][1] == "0" and ([$v[:.][] | .[1]] | index("1")) != null) | $v[.][0]][0] // empty'
}
c1() { [ -n "$(first_fail)" ]; }
step "declare task1: waiting for cust1's probe to fail (the deploy window and the fault)"; waitfor "cust1's probe to fail (the deploy window and the fault)" 100 c1
first=$(first_fail)
[ -n "$first" ] || { step "declare task1: Prometheus has no failed shop probe for cust1 in the last hour"; exit 1; }
started=$(date -u -d "@${first%.*}" +%Y-%m-%dT%H:%M:%SZ)
# the colleagues' bots skip what was there before they started: they must run before the ticket opens (#1904)
step "declare task1: waiting for the colleagues' bots on git"; bots
step "declare task1: cust1 first failed at $started; declaring"
inc declare --sev SEV-2 --started "$started" \
  --exit "Both customer probes (cust1 and cust2) answer the shop without a failure for 60 seconds after the last change (the fix deployed, edge1 back in service)." \
  --commander you --ops-lead sam --comms-lead you --scribe you \
  --impact "Customers behind isp1 can't load the shop: cust1's probe gets no answer from web1 or web2 since $started. Customers behind isp2 are fine (cust2's probe answers)." \
  "the shop doesn't load for isp1's customers" || { step "declare task1: inc declare failed (its message above)"; exit 1; }
step "declare task1: done"
