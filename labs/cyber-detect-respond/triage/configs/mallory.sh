# mallory: the attacker, somewhere on the internet. Its defense test in Tests (defense-test-soc, from
# /opt/defense-tests) sends a small port scan of srv1 and slow password guesses for the deploy account.
ip link set eth1 mtu 1500
ip addr add 203.0.113.66/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 203.0.113.1
ln -sf /opt/defense-tests/defense-test-soc /usr/local/bin/defense-test-soc   # the Tests panel's defense tests
true
