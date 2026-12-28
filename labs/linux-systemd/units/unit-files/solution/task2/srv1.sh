# kill the main process the hard way, then wait for systemd to start it again (RestartSec=2)
kill -9 "$(systemctl show -p MainPID --value statuspage.service)" 2>/dev/null
timeout 20 sh -c 'until [ "$(systemctl is-active statuspage.service)" = active ] && [ "$(systemctl show -p NRestarts --value statuspage.service)" -ge 1 ]; do sleep 1; done'
true
