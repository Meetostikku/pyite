# three calls, three endings: the echo test answers; carol's phone is busy; bob's rings and alice gives up after 6 s
phone call 600 >/dev/null
sleep 5
phone hangup >/dev/null
sleep 1
phone call 1003 >/dev/null
sleep 3
phone hangup >/dev/null
sleep 1
phone call 1002 >/dev/null
sleep 6
phone hangup >/dev/null
sleep 1
