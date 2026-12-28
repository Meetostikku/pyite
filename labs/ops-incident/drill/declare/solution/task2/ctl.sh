# Task 2: the roles are in the ticket from task 1; wait until sam has joined it (his bot, a few seconds)
. /usr/local/lib/sol-lib.sh
gitea
step "declare task2: start"
bots; step "declare task2: waiting for sam to join the ticket"; c1() { inc show | grep -q "operations lead on this one"; }; waitfor "sam to join the ticket" 60 c1
step "declare task2: done"
