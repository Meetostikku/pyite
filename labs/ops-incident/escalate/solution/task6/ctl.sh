# Task 6: restore the path through isp1, which only our own change blocks: ask what changed, then roll CHG-1014 back
# through the pipeline (its deploy also takes out the drain). Task 7's script waits for what is still running.
. /usr/local/lib/sol-lib.sh
# this script's own budget: a host node's solution has 420 s under the lab tests (labctl HOST_APPLY_TIMEOUT_TEST).
# sam's rollback waits for jo's approval and the deploy (inc-revert: up to about 6 min); task 7 waits for the rest (#1963)
SOL_END=$((SECONDS + 380))
gitea
step "task6: start"
inc show | grep -q '^/ask sam rollback' || inc say '/ask sam rollback?' || exit 1
bots; c1() { inc show | grep -q "What changed lately"; }; waitfor "sam's answer about recent changes" 40 c1
inc show | grep -q '^/sam roll back CHG-1014' || inc say '/sam roll back CHG-1014' || exit 1
rolled() { inc show | grep -qE '^(Rolled back|The rollback did not finish): CHG-1014'; }
softwait "sam's answer to the rollback" 300 rolled && step "task6: done"
true
