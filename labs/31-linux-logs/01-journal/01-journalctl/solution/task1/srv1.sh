mkdir -p /root/answers
journalctl -q -u ledger.service -p err -o cat --no-pager | sed -n 's/^batch \([0-9]*\) rejected.*/\1/p' | tail -1 > /root/answers/rejected-batch
