# Task 3: the mitigation in the timeline, at the time sam reported it done
. /usr/local/lib/sol-lib.sh
gitea
step "command task3: start"
inc show | grep -qE '^[0-9T:-]{19}Z .*(drain|roll)' && exit 0
step "command task3: waiting for sam's answer to the drain (task 2)"; c1() { inc show | grep -qE '^(Done|That did not work): drain edge1|^Rolled back'; }; waitfor "sam's answer to the drain" 90 c1
t=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.config/gitea/token)" \
  "http://git:3000/api/v1/repos/ops/tracker/issues/$(inc list | awk '/\[open\]/{print substr($1,2); exit}')/comments?limit=200" |
  jq -r '[.[] | select(.user.login == "sam" and (.body | test("^(Done: drain|Rolled back)")))][0].created_at' | sed 's/+00:00/Z/')
inc tl --at "$t" "mitigated: sam drained edge1, all traffic through edge2; cust1's probe answers again" || exit 1
step "command task3: done"
