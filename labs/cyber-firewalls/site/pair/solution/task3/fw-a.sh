# Task 3: fail fw-a while the HA test runs, then bring it back
# wait (up to 30 s) until the test's session to web1 runs through fw-a
for i in $(seq 150); do conntrack -L -p tcp --orig-dst 172.16.20.10 --dport 22 --state ESTABLISHED 2>/dev/null | grep -q . && break; sleep 0.2; done
pkill -x keepalived
# wait (up to 10 s) until fw-a has let go of the addresses
for i in $(seq 50); do ip -4 addr show | grep -q ' 172.16.20.1/' || break; sleep 0.2; done
sleep 10      # fw-b holds the addresses while the test runs its grid
keepalived -D
# wait (up to 20 s) until fw-a takes the addresses back, then (up to 30 s) until the test closes its session
for i in $(seq 100); do ip -4 addr show | grep -q ' 172.16.20.1/' && break; sleep 0.2; done
for i in $(seq 150); do conntrack -L -p tcp --orig-dst 172.16.20.10 --dport 22 --state ESTABLISHED 2>/dev/null | grep -q . || break; sleep 0.2; done
