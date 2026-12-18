# Task 3 (the assessor's outside test): try srv1's three services and fw1's SSH from the Internet.
for p in 80 22 8080; do timeout 3 bash -c "echo > /dev/tcp/192.168.2.10/$p" 2>/dev/null && echo "srv1 tcp/$p: open" || echo "srv1 tcp/$p: no answer"; done
timeout 3 bash -c "echo > /dev/tcp/203.0.113.1/22" 2>/dev/null && echo "fw1 tcp/22: open" || echo "fw1 tcp/22: no answer"
