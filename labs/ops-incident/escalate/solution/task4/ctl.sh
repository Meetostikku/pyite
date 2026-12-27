# Task 4: page dana (outside the rotation) for the SEV-1, wait for her acknowledgement, acknowledge your own page for
# the wider outage, and record the page in the timeline
. /usr/local/lib/sol-lib.sh
# this script's own budget: a host node's solution has 420 s under the lab tests (labctl HOST_APPLY_TIMEOUT_TEST), and
# on a busy machine dana's acknowledgement and the pager's page have taken longer than sol-lib's 100 s (#1963)
SOL_END=$((SECONDS + 380))
gitea
step "task4: start"
pages() { curl -s --max-time 20 --retry 3 http://mon:9095/api/pages; }
[ -n "$(pages | jq -r '.[] | select(.primary == "dana") | .id')" ] || inc page dana "SEV-1 INC #$(inc list | awk '/\[open\]/{print substr($1,2); exit}'): the shop doesn't load for any customer; our one path left, isp2, keeps failing. Please call isp2's NOC." || exit 1
c1() { pages | jq -e '[.[] | select(.primary == "dana" and .acked_by == "dana")] | length > 0' >/dev/null; }
step "task4: waiting for dana to acknowledge"; waitfor "dana's acknowledgement" 120 c1
c2() { pages | jq -e '[.[] | select(.primary == "you" and .source == "alertmanager")] | length > 1' >/dev/null; }
softwait "the pager's page to you for the wider outage" 240 c2
inc ack
inc show | grep -qE '^[0-9T:-]{19}Z paged dana' || inc tl "paged dana (head of infrastructure, outside the rotation) for the SEV-1: she calls isp2's NOC. She acknowledged." || exit 1
step "task4: done"
