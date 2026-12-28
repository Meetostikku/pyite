# Task 8: close only after the soak: both probes clean for 60 s (the exit criteria), then the resolved entry, the
# postmortem issue, the last status update, and the close
. /usr/local/lib/sol-lib.sh
# this script's own budget: a host node's solution has 420 s under the lab tests (labctl HOST_APPLY_TIMEOUT_TEST), and
# on a busy machine sam's scripted answers and the soak have taken longer than sol-lib's 100 s (#1963)
SOL_END=$((SECONDS + 380))
gitea
step "task8: start"
i=$(inc list | awk '/\[open\]/{print substr($1,2); exit}')
[ -n "$i" ] || exit 0
soak() { [ "$(curl -s --max-time 20 --retry 3 --get --data-urlencode 'query=count(min_over_time(ops_probe_success{target="shop"}[70s]) == 1)' \
  http://mon:9090/api/v1/query | jq -r '.data.result[0].value[1] // 0')" = 2 ]; }
probes() {   # out of time: what each customer's probes and edge2's BGP looked like, for the log
  for c in cust1 cust2; do
    curl -s --max-time 20 --retry 3 --get --data-urlencode "query=avg_over_time(ops_probe_success{target=\"shop\",customer=\"$c\"}[70s])" \
      http://mon:9090/api/v1/query | jq -r --arg c "$c" '"solution: \($c): share of clean probes over 70 s: \(.data.result[0].value[1] // "none")"'
  done
  ssh -n edge2 'show bgp summary' | grep -E '^(10|100)\.' | sed 's/^/solution: edge2: /'
}
step "task8: waiting for the soak: both probes clean for 60 s"
if ! softwait "the soak" 300 soak; then probes; exit 1; fi
T=$(cat /root/.config/gitea/token); API=http://git:3000/api/v1/repos/ops/tracker
pm=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" "$API/issues?type=issues&labels=postmortem&state=all" | jq -r '.[0].number // empty')
if [ -z "$pm" ]; then
  lab=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" $API/labels | jq '[.[] | select(.name == "postmortem") | .id]')
  pm=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" -H 'Content-Type: application/json' -X POST $API/issues \
    -d "$(jq -n --arg b "Blameless review of incident #$i: the shop unreachable for isp1's customers, then for every customer while isp2 failed and we were on one path." --argjson l "$lab" '{title: "Postmortem: INC #'"$i"'", body: $b, labels: $l}')" | jq -r .number)
fi
inc tl "resolved: every exit criterion held: both customer probes clean for over 60 s, edge1 back in service, isp2's fault fixed (dana). Postmortem: #$pm" || exit 1
inc say "/status resolved: The issue is resolved: every customer can load the shop again. We are sorry for the trouble, and we will review what happened." || exit 1
sleep 5
inc close "$i" || exit 1
step "task8: done"
