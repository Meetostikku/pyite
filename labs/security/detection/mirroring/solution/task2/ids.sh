# Suricata in IDS mode on the sensor port, one capture thread, no rules yet; -D runs it in the background.
# A Suricata already running is stopped first, and given time to exit (it removes its pid file as it goes).
pkill -x Suricata-Main 2>/dev/null
for i in $(seq 1 40); do pgrep -x Suricata-Main >/dev/null || break; sleep 0.5; done
rm -f /var/run/suricata.pid
suricata -c /etc/suricata/suricata.yaml --af-packet=eth1 --runmode=single -S /etc/suricata/rules/local.rules -D
