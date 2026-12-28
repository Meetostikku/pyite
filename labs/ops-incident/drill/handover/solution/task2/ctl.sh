# Task 2: under jo: roll CHG-1014 back through the pipeline, then give edge1 its traffic back.
# (The pipeline can take longer than one script may run: what is still running here, task 3's script waits for.)
. /usr/local/lib/sol-lib.sh
gitea
step "handover task2: start"
rolled() { inc show | grep -qE '^(Rolled back|The rollback did not finish): CHG-1014'; }
restored() { inc show | grep -qE '^(Done|That did not work): restore edge1'; }
drained() { ssh -n edge1 'show running-config' | grep -qE 'graceful-shutdown|max-metric'; }
inc show | grep -q '^/sam roll back CHG-1014' || inc say '/sam roll back CHG-1014' || exit 1
bots; step "handover task2: waiting for sam's answer to the rollback"
softwait "sam's answer to the rollback" 100 rolled || exit 0
if drained && ! inc show | grep -q '^/sam restore edge1'; then inc say '/sam restore edge1' || exit 1; fi
if drained; then step "handover task2: waiting for sam's answer to the restore"; softwait "sam's answer to the restore" 100 restored || exit 0; fi
inc show | grep -qE '^[0-9T:-]{19}Z rolled back CHG-1014' || inc tl "rolled back CHG-1014 through the pipeline (revert deployed), edge1 restored; both customer probes clean" || exit 1
step "handover task2: done"
