mkdir -p /root/answers
journalctl -q CUSTOMER=C-2291 -o cat --no-pager | grep -c "refund issued" > /root/answers/c2291-refunds
