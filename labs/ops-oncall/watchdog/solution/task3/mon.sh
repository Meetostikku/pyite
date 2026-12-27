# Task 3: priya's deploy takes the shop down and nobody is paged; jo's forgotten 30-day silence on service=shop is
# found in Alertmanager and expired, the page goes out; a guard flags any silence longer than 2 hours.
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: watchdog task3"
oncall-change deploy 120
for i in $(seq 60); do
  amtool alert query --active --silenced alertname=ShopDownFromCustomer | grep -q ShopDownFromCustomer && break; sleep 1
done
amtool alert query --silenced service=shop
amtool silence query
jo=$(amtool silence query -o json | jq -r '.[] | select(.createdBy == "jo") | .id')
[ -z "$jo" ] || amtool silence expire $jo
for i in $(seq 50); do
  pyite-pager pages --open | grep -q ShopDownFromCustomer && break; sleep 1
done
pyite-pager pages --open
cat > /root/oncall/silence-guard <<'SH'
#!/bin/sh
# silence-guard: Copperleaf's rule is that a silence lasts at most 2 hours; a longer change gets a new one.
# Lists every active silence longer than that, and exits 1 if there is one. MAX in seconds, default 7200.
max=${1:-7200}
long=$(amtool silence query -o json | jq -r --argjson max "$max" '
  def t: sub("\\.[0-9]+"; "") | fromdateiso8601;
  .[] | select((.endsAt | t) - (.startsAt | t) > $max)
      | "\(.id)  by \(.createdBy)  until \(.endsAt[0:16])  \(.comment)"')
if [ -n "$long" ]; then
  echo "silences longer than $((max / 60)) minutes:"
  echo "$long"
  exit 1
fi
echo "no silence longer than $((max / 60)) minutes"
SH
chmod 755 /root/oncall/silence-guard
/root/oncall/silence-guard
