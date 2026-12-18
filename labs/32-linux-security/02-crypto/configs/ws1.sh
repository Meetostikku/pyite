# ws1: the administrator's workstation. Lab 1 keeps the office CA here; lab 2 is alice's machine.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1
grep -q 'srv1.office.test' /etc/hosts || echo '192.168.1.10 srv1.office.test srv1' >> /etc/hosts
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice

# root and alice each get an SSH key pair at lab start (made here, never stored with the lab), and alice's
# account on srv1 trusts both (hardening-ssh-keys shows how such a key is made and handed over for real)
install -d -m 700 /root/.ssh
[ -f /root/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C root@ws1 -f /root/.ssh/id_ed25519
install -d -m 700 -o alice -g alice /home/alice/.ssh
[ -f /home/alice/.ssh/id_ed25519 ] || su alice -c "ssh-keygen -q -t ed25519 -N '' -C alice@ws1 -f /home/alice/.ssh/id_ed25519"
# lab plumbing, at start-up only: send the two public keys to srv1, and take srv1's host key into the
# system-wide list of known hosts (as an admin would after checking its fingerprint on srv1's console)
setsid sh -c 'for i in $(seq 90); do
  cat /root/.ssh/id_ed25519.pub /home/alice/.ssh/id_ed25519.pub | nc -N -w 3 192.168.1.10 7999 2>/dev/null && break; sleep 1
done
for i in $(seq 90); do
  if timeout 5 nc -l 7998 > /run/srv1.key 2>/dev/null && grep -q "^ssh-ed25519 " /run/srv1.key; then
    k=$(cut -d" " -f1,2 /run/srv1.key); echo "srv1.office.test,srv1,192.168.1.10 $k" > /etc/ssh/ssh_known_hosts; chmod 644 /etc/ssh/ssh_known_hosts; exit 0
  fi
done' >/dev/null 2>&1 < /dev/null &

# --- lab 1 (tls-certificates): an empty folder for the office CA
install -d -m 700 /root/ca

# --- lab 2 (gpg): a notice alice will sign for everyone to check
printf 'From Monday the office opens at 08:00.\n-- Alice\n' > /home/alice/notice.txt
chown alice:alice /home/alice/notice.txt
true
