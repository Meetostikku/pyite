mkdir -p /root/answers
tr '\0' '\n' < /proc/$(pgrep -x exporter)/environ | sed -n 's/^EXPORTER_PORT=//p' > /root/answers/exporter-port
