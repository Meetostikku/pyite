# Task 3: alex's higher limit on s2, merged with a waiver that has an owner, a reason and an expiry
R=/root/routers; for i in $(seq 180); do [ -d $R/.git ] && break; sleep 1; done; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@"; }
for i in $(seq 60); do n=$(api GET "/pulls?state=all&limit=50" | jq -r '[.[] | select(.head.label == "alex/s2-route-server-test")][0].number // empty'); [ -n "$n" ] && break; sleep 3; done
if [ "$(api GET /pulls/$n | jq -r .merged)" != true ]; then
  git fetch -q origin; git switch -q -C alex/s2-route-server-test origin/alex/s2-route-server-test
  if ! grep -q "router: s2" policy/waivers.yml; then
    cat > policy/waivers.yml <<EOF_W
# Approved exceptions to policy/rules.yml. Each needs: rule (a waivable rule's id), router (a hostname), owner
# (who answers for it), reason, and expires (YYYY-MM-DD, at most max_waiver_days ahead). An expired waiver no
# longer counts: the finding fails again.
waivers:
  - rule: max-prefix
    router: s2
    owner: alex
    reason: "route-server feed test on staging, about 3000 prefixes; pull request #$n"
    expires: $(date -d '+14 days' +%F)
EOF_W
    git commit -qam "policy: waive max-prefix on s2 for the route-server test" && git push -q origin alex/s2-route-server-test
  fi
  git switch -q main
  for i in $(seq 60); do s=$(api GET "/commits/$(api GET /pulls/$n | jq -r .head.sha)/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / policy (pull_request)")] | sort_by(-.id) | .[0].status // "none"'); [ "$s" = success ] && break; sleep 3; done
  api POST /pulls/$n/reviews -d '{"event": "APPROVED", "body": "Waiver added: owner alex, 14 days."}' >/dev/null
  pr merge "$n"
fi
git fetch -q origin; git reset -q --hard origin/main
