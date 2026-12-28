# Task 2: discovery from every Copperleaf router and both web servers, into one file
set -eu
echo "solution: Task 2, docs-collect"
mkdir -p /root/docs && cd /root/docs
docs-collect -o discovery.json
