# Task 1: a fresh discovery, then the reconcile report saved before anything is fixed
set -eu
echo "solution: Task 1, reconcile-before.txt"
cd /root/docs && docs-collect -o discovery.json >/dev/null
if ! { [ -s reconcile-before.txt ] && grep -q "core1 eth5 -- core2 eth5" reconcile-before.txt; }; then
  docs-reconcile discovery.json > reconcile-before.txt || true    # exit 1 means "they differ", which is the point here
fi
grep -q "core1 eth5 -- core2 eth5" reconcile-before.txt
