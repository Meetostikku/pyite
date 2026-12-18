ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null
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
