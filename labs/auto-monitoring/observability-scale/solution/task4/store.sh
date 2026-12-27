# Task 4: take the long-term store down for a minute, then bring it back
promctl stop
sleep 60
promctl start
sleep 30
