# the receiving phone's statistics for the call, then hang up
phone cli call dump_q >/dev/null
sleep 2
phone hangup >/dev/null
true
