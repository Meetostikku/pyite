# mx2 sends its aggregate reports now, instead of waiting for the end of the day.
# First make sure at least one message has been checked against pyite.lab's new DMARC record, so the
# report has a row to carry (the lab's Part 1 spoofs do this too; this keeps the step self-contained).
# The message comes from this server's own external address, which rspamd treats as remote and scans.
# We seed in a short loop and wait until rspamd has logged a DMARC verdict for pyite.lab, so a stale
# "no such record" answer cached just before the record was published cannot leave the report empty.
i=0
while [ "$i" -lt 12 ]; do
  printf 'From: Dana Boss <ceo@pyite.lab>\r\nTo: carol@partner.lab\r\nSubject: seed %s\r\n\r\nseed\r\n' "$(date +%s)-$i" |
    curl -s -m 10 smtp://192.168.6.10 --mail-from ceo@pyite.lab --mail-rcpt carol@partner.lab -T - >/dev/null 2>&1 || true
  sleep 2
  if grep "DMARC_POLICY" /var/log/rspamd/rspamd.log | grep -q "pyite.lab"; then break; fi
  i=$((i + 1))
done
pyite-dmarc-report
sleep 2
