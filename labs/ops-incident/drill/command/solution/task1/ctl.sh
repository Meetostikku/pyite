# Task 1: ask sam for the state of the network, in the ticket; wait for his answer
. /usr/local/lib/sol-lib.sh
gitea
step "command task1: start"
inc show | grep -q '^/ask sam status' || inc say '/ask sam status' || exit 1
bots; step "command task1: waiting for sam's status answer"; c1() { inc show | grep -q "network right now"; }; waitfor "sam's status answer" 80 c1
step "command task1: done"
