# saas: a software-as-a-service app on the Internet (198.51.100.14), the kind a company rents rather than
# runs. The lab's host image already serves a page on port 80 ("hello from saas"); plain HTTP keeps the lab
# simple, where a real one would be HTTPS.
ip addr add 198.51.100.14/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 198.51.100.13
true
