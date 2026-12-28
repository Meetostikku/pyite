# pc2: a desk at branch 2 on 10.2.0.0/24, its edge router is 10.2.0.1. It also stands in for the branch's
# printer, whose management page answers on TCP 8080 (for people in the office only).
ip addr add 10.2.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.2.0.1
mkdir -p /srv/printer && echo "printer at branch 2: status page" > /srv/printer/index.html
(cd /srv/printer && setsid python3 -m http.server 8080 </dev/null >/dev/null 2>&1 &)
true
