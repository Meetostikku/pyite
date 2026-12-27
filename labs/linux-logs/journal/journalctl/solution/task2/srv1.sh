# wait for monitor's report (one to two minutes after the start), then list ledger's batches inside its window
for i in $(seq 120); do
  w=$(journalctl -q -t monitor -o cat --no-pager | sed -n 's/^payments were slow from \(.*\) to \(.*\)$/\1|\2/p' | tail -1)
  [ -n "$w" ] && break
  sleep 2
done
b=$(journalctl -q -u ledger.service --since "${w%|*}" --until "${w#*|}" -o cat --no-pager | sed -n 's/^batch \([0-9]*\) .*/\1/p')
mkdir -p /root/answers
echo "$(echo "$b" | head -1) $(echo "$b" | tail -1)" > /root/answers/slow-window
