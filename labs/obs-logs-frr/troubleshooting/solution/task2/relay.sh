# Task 2: the relay forwarded r4's session-down message (PXVXG-TFNNT) and the NOTIFICATIONs (HZN6M-XRM1G, H7QV4-WR3ZD) but not
# the session-up message, whose ID (N9HHH-F8H1M) was missing from the table. Add it, and nothing more.
cat > /etc/rsyslog.d/r4-forward.json <<'JSON'
{ "version": 1, "nomatch": "no", "type": "string",
  "table": [ {"index": "PXVXG-TFNNT", "value": "yes"}, {"index": "HZN6M-XRM1G", "value": "yes"},
             {"index": "H7QV4-WR3ZD", "value": "yes"}, {"index": "N9HHH-F8H1M", "value": "yes"} ] }
JSON
systemctl restart rsyslog
sleep 2
