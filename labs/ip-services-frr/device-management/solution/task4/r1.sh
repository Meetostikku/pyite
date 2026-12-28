# Task 4: r1 takes its time from noc. -x: in a container chronyd may not set the clock itself.
mkdir -p /etc/chrony
echo 'server 192.168.2.10 iburst' > /etc/chrony/chrony.conf
pkill chronyd; for i in $(seq 50); do pgrep -x chronyd >/dev/null || break; sleep 0.2; done; chronyd -x -f /etc/chrony/chrony.conf
