# Task 1: the documents, generated from NetBox
set -eu
echo "solution: Task 1, docs-generate -o site"
cd /root/docs && docs-generate -o site
test -s site/network.svg && test -s site/ip-plan.md
