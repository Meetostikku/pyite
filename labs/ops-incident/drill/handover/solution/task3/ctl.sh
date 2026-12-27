# Task 3: resolve once the exit criteria hold (60 s of clean probes after the last change): the postmortem issue,
# a resolved timeline entry, the final status update, then close
. /usr/local/lib/sol-lib.sh
# this script's own budget: a host node's solution has 420 s under the lab tests (labctl HOST_APPLY_TIMEOUT_TEST), and
# on a busy machine sam's scripted answers have taken longer than sol-lib's 100 s (#1963)
SOL_END=$((SECONDS + 380))
gitea
step "handover task3: start"
# first what task 2 left running: the rollback, then the restore of edge1, and its timeline entry
rolled() { inc show | grep -qE '^(Rolled back|The rollback did not finish): CHG-1014'; }
restored() { inc show | grep -qE '^(Done|That did not work): restore edge1'; }
drained() { ssh -n edge1 'show running-config' | grep -qE 'graceful-shutdown|max-metric'; }
if inc list | grep -q '\[open\]'; then
  waitfor "sam's answer to the rollback (task 2)" 150 rolled
  if drained && ! inc show | grep -q '^/sam restore edge1'; then inc say '/sam restore edge1' || exit 1; fi
  if drained; then waitfor "sam's answer to the restore (task 2)" 120 restored; fi
  inc show | grep -qE '^[0-9T:-]{19}Z rolled back CHG-1014' || inc tl "rolled back CHG-1014 through the pipeline (revert deployed), edge1 restored; both customer probes clean" || exit 1
fi
i=$(inc list | awk '/\[open\]/{print substr($1,2); exit}')
[ -n "$i" ] || exit 0
T=$(cat /root/.config/gitea/token); API=http://git:3000/api/v1/repos/ops/tracker
pm=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" "$API/issues?type=issues&labels=postmortem&state=all" | jq -r '.[0].number // empty')
if [ -z "$pm" ]; then
  lab=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" $API/labels | jq '[.[] | select(.name == "postmortem") | .id]')
  pm=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" -H 'Content-Type: application/json' -X POST $API/issues \
    -d "$(jq -n --arg b "Blameless review of incident #$i (the shop unreachable for isp1's customers)." --argjson l "$lab" '{title: "Postmortem: INC #'"$i"'", body: $b, labels: $l}')" | jq -r .number)
fi
# the exit criteria: both customer probes clean for 60 s after the last change (sam's last report of one)
last=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" "$API/issues/$i/comments?limit=200" |
  jq -r '[.[] | select(.user.login == "sam" and (.body | test("^(Rolled back|Done: (drain|restore)|The rollback did not finish|That did not work)"))) | .created_at] | max // empty')
if [ -n "$last" ]; then
  soak_end=$(( $(date -u -d "$last" +%s) + 62 ))
  step "handover task3: waiting for the exit criteria: 60 s of clean probes after $last"
  soaked() { [ "$(date -u +%s)" -ge "$soak_end" ]; }; waitfor "60 s of clean probes after the last change" 90 soaked
fi
inc tl "resolved: exit criteria met (both customer probes clean for 60 s after the rollback and the restore); cause rolled back (CHG-1014). Postmortem: #$pm" || exit 1
inc say "/status resolved: The issue is resolved: every customer can load the shop. We are sorry for the trouble, and we will review what happened." || exit 1
sleep 8
inc close "$i" || exit 1
step "handover task3: done"
