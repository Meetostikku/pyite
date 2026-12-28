# Task 3: the network as discovered, and the overlay of NetBox against it
set -eu
echo "solution: Task 3, docs-generate --discovery"
cd /root/docs && docs-collect -o discovery.json >/dev/null
docs-generate -o site --discovery discovery.json
test -s site/overlay.svg
