# Log in again once the server side is fixed (radius.sh runs right after this file):
# restart the supplicant a few seconds from now, detached from this shell
setsid sh -c 'sleep 8; pkill -x wpa_supplicant; for i in $(seq 50); do pgrep -x wpa_supplicant >/dev/null || break; sleep 0.2; done; wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf' >/dev/null 2>&1 < /dev/null &
