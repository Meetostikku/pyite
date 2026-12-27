# Task 2: a test page left alone (it goes on to jo after 60 s), and one acknowledged with a note
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: step 1/3, is the pager running?"
curl --max-time 20 --retry 3 -sf http://127.0.0.1:9095/healthz >/dev/null || { echo "solution: the pager doesn't answer on :9095"; exit 1; }
echo "solution: step 2/3, a test page nobody answers"
pyite-pager test --to you --severity critical "escalation drill: nobody answers this one" || exit 1
echo "solution: step 3/3, a test page acknowledged with a note"
id=$(pyite-pager test --to you --severity critical "ack drill" | awk '{print $1}')
[ -n "$id" ] || { echo "solution: the pager made no page"; exit 1; }
pyite-pager ack "$id" --by you --note "on it: checking the shop from cust1 first"
