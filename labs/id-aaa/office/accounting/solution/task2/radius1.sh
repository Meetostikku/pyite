# Task 2: end carol's laptop session on sw1 now, so its next login takes her new group
sleep 3
echo 'Calling-Station-Id=02-00-00-00-00-10' | radclient -x -r 2 -t 3 10.60.1.2:3799 disconnect sw1-das-secret || true  # a NAK (no such session, e.g. a second run) is not an error here
