# Task 2: back up r1's configuration over SCP, with alex's key
scp -o StrictHostKeyChecking=accept-new -o BatchMode=yes alex@192.168.1.1:/etc/opt/srlinux/config.json /root/r1-config.json
