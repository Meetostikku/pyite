# Task 2: back up r1's saved configuration over SCP, with alex's key
scp -o StrictHostKeyChecking=accept-new -o BatchMode=yes alex@192.168.1.1:/etc/frr/frr.conf /root/r1-frr.conf
