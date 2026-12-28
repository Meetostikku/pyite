# the calls are recorded: carol's phone rings (180) until answered again, as in the earlier steps
sed -i 's/^--auto-answer 486$/--auto-answer 180/' /etc/pyite/phone.cfg
phone restart >/dev/null
# wait (up to 30 s) until the restarted phone is registered again, so the next call reaches it (#1909)
for i in $(seq 30); do phone status 2>/dev/null | grep -q "200/OK" && break; sleep 1; done
