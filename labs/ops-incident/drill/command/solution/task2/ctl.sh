# Task 2: ask what changed, then mitigate first: drain edge1 so all traffic goes through edge2, before anyone knows
# whether CHG-1014 is the cause. Already drained or rolled back: nothing to do.
. /usr/local/lib/sol-lib.sh
gitea
step "command task2: start"
inc show | grep -q '^/ask sam rollback' || inc say '/ask sam rollback?' || exit 1
bots; step "command task2: waiting for sam's answer about recent changes"; c1() { inc show | grep -q "What changed lately"; }; waitfor "sam's answer about recent changes" 80 c1
inc show | grep -qE '^(Done: drain|Rolled back)' && exit 0
inc show | grep -q '^/sam drain edge1' || inc say '/sam drain edge1' || exit 1
bots; step "command task2: waiting for sam's answer to the drain"; c2() { inc show | grep -qE '^(Done|That did not work): drain edge1'; }; softwait "sam's answer to the drain" 100 c2 && step "command task2: done"
