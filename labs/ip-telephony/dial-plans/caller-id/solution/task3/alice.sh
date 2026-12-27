# two calls with the number withheld: a UK number (carrier-a, trusted) and a US number (carrier-b, not trusted)
phone call 14102079460123 >/dev/null
sleep 3
phone hangup >/dev/null
sleep 1
phone call 1410012025550123 >/dev/null
sleep 3
phone hangup >/dev/null
