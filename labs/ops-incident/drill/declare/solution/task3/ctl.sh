# Task 3: acknowledge the page as you, and start the timeline: when cust1 first failed (the ticket's Started
# field), and the acknowledgment and the declaration now. Entries already there: none added again.
. /usr/local/lib/sol-lib.sh
gitea
step "declare task3: start"
step "declare task3: waiting for the page from the pager"; c2() { [ "$(curl -s --max-time 20 --retry 3 http://mon:9095/api/pages | jq length)" -gt 0 ] 2>/dev/null; }; waitfor "the page from the pager" 90 c2
for id in $(curl -s --max-time 20 --retry 3 http://mon:9095/api/pages | jq -r '.[] | select(.acked_at == null) | .id'); do
  curl -s --max-time 20 --retry 3 -X POST -H 'Content-Type: application/json' -d '{"by": "you", "note": "on it: declaring an incident"}' \
    http://mon:9095/api/pages/$id/ack >/dev/null
done
n=$(inc show | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z ')
[ "$n" -ge 2 ] && exit 0
started=$(inc show | awk '/^### Started/{getline; getline; print; exit}')
inc tl --at "$started" "cust1's probe gets no answer from the shop (first failed probe, Prometheus)" || exit 1
inc tl "page acknowledged; incident declared SEV-2, you commander, sam operations lead" || exit 1
step "declare task3: done"
