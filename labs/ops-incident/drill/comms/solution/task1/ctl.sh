# Task 1: two updates for priya, each with impact, what we're doing and the next update; the second one later in
# the incident (35 s after the first: the drill compresses time). Updates already there: none sent again.
. /usr/local/lib/sol-lib.sh
gitea
step "comms task1: start"
n=$(inc show | grep -c '^Update for @priya')
[ "$n" -ge 2 ] && exit 0
[ "$n" -ge 1 ] || inc say "$(printf 'Update for @priya\nImpact: customers whose Internet provider is isp1 could not load the shop from %s; customers on isp2 were not affected.\nDoing: we moved all traffic to our second Internet connection, and the shop loads for every customer again. We are still looking for the cause.\nNext update: in 30 minutes, or sooner if anything changes.' "$(inc show | awk '/^### Started/{getline; getline; print; exit}')")" || exit 1
step "comms task1: the second update in 35 seconds"; sleep 35
inc say "$(printf 'Update for @priya\nImpact: none right now; the shop has answered every customer probe since the traffic moved.\nDoing: we are checking last night'"'"'s change to edge1 before we undo the traffic move.\nNext update: in 30 minutes, or when the cause is confirmed.')" || exit 1
step "comms task1: done"
