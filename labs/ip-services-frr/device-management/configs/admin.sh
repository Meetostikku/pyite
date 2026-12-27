ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null
# a test key pair for this lab only: alex, the engineer, logs in to r1 with it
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
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXZkw2sSNrOdfetMQNtJuV9hFkiebp490rF+9nkkc0C alex@admin' > /root/.ssh/id_ed25519.pub
chmod 600 /root/.ssh/id_ed25519
# try-login USER PASSWORD [COMMAND]: one non-interactive password login to r1, for the Tests
# panel and the checks. (In a terminal, just type: ssh USER@192.168.1.1)
cat > /usr/local/bin/try-login <<'SH'
#!/bin/bash
user=$1; pass=$2; shift 2
askpass=/run/try-login.askpass
printf '#!/bin/sh\necho "%s"\n' "$pass" > "$askpass"; chmod 700 "$askpass"
SSH_ASKPASS=$askpass SSH_ASKPASS_REQUIRE=force DISPLAY=none timeout 60 \
  ssh -o StrictHostKeyChecking=accept-new -o PubkeyAuthentication=no -o NumberOfPasswordPrompts=1 \
      -o PreferredAuthentications=password,keyboard-interactive "$user@192.168.1.1" "${@:-show version}" 2>&1 \
  | grep -vE '^[.:]'
exit 0
SH
chmod +x /usr/local/bin/try-login
