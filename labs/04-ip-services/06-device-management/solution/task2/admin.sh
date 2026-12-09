# Task 2: back up r1's configuration over SCP, with alex's key
# (r1 needs a few seconds to start the SSH server Task 1 turned on, so try again for up to a minute)
for i in $(seq 30); do
  scp -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=5 \
    alex@192.168.1.1:/etc/opt/srlinux/config.json /root/r1-config.json && break
  sleep 2
done
