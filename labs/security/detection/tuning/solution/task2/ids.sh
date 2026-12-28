# At most one admin page alert per source per minute
cat >> /etc/suricata/threshold.config <<'CONF'
threshold gen_id 1, sig_id 1000001, type limit, track by_src, count 1, seconds 60
CONF
kill -USR2 $(cat /var/run/suricata.pid)
