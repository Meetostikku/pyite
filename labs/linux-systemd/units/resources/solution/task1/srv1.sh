systemctl set-property statuspage.service MemoryMax=64M TasksMax=16
# the script's process number, from statuspage's branch of the tree
mkdir -p /root/answers
systemd-cgls --no-pager -u statuspage.service | grep '/bin/sh /usr/local/bin/statuspage' | grep -o '[0-9][0-9]*' | head -1 > /root/answers/statuspage-pid
