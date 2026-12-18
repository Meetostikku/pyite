# ws1: the admin's workstation. It gets its own SSH key pair at lab start (never stored in the lab).
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1
mkdir -p /root/answers
install -d -m 700 /root/.ssh
[ -f /root/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C root@ws1 -f /root/.ssh/id_ed25519
# lab plumbing: hand the public key to srv1 once, so the git account there accepts it
setsid sh -c 'for i in $(seq 60); do
  nc -N -w 3 192.168.1.10 7999 < /root/.ssh/id_ed25519.pub 2>/dev/null && exit 0; sleep 1
done' >/dev/null 2>&1 < /dev/null &
true
