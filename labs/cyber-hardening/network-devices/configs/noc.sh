ip addr add 192.168.2.10/24 dev eth1
ip addr add 192.168.3.10/24 dev eth2
ip -6 route del default dev eth0 2>/dev/null
# a test key pair for this lab only: alex, the network engineer, logs in to r1 and r2 with it
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACBF2ZMNrEjaznX3rTEDbSblfYRZInm6ePdKxfvZ5JHNAgAAAJCEB1L8hAdS
/AAAAAtzc2gtZWQyNTUxOQAAACBF2ZMNrEjaznX3rTEDbSblfYRZInm6ePdKxfvZ5JHNAg
AAAEA0agmjqDY2V1PCvD3njOEFiugpzahogBz2FUZsXFYZ3EXZkw2sSNrOdfetMQNtJuV9
hFkiebp490rF+9nkkc0CAAAACmFsZXhAYWRtaW4BAgM=
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
cat > /root/.ssh/config <<'CONF'
Host r1
  HostName 192.168.2.1
Host r2
  HostName 192.168.3.1
Host *
  User alex
  StrictHostKeyChecking accept-new
  ConnectTimeout 5
CONF
# --- syslog: a tiny receiver on udp/514 that writes each message on its own line, exactly as it
# arrived, with the time it arrived and who sent it. Read it: cat $(which syslog-recv)
cat > /usr/local/bin/syslog-recv <<'PY'
#!/usr/bin/env python3
import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("0.0.0.0", 514))
with open("/var/log/remote.log", "a", buffering=1) as log:
    while True:
        data, (ip, port) = s.recvfrom(8192)
        log.write(f"{time.strftime('%H:%M:%S')} from {ip}: {data.decode(errors='replace').rstrip()}\n")
PY
chmod +x /usr/local/bin/syslog-recv
touch /var/log/remote.log
setsid syslog-recv >/dev/null 2>&1 < /dev/null &
# --- NTP (chrony): serve this machine's clock to the lab at stratum 8, never adjust it
cat > /etc/chrony/noc.conf <<'CONF'
local stratum 8
allow 192.168.0.0/16
CONF
chronyd -x -f /etc/chrony/noc.conf
