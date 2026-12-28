# Restart pc1's 802.1X supplicant so it logs in again as alice (Gitea #140)
pkill wpa_supplicant 2>/dev/null; for i in $(seq 50); do pgrep -x wpa_supplicant >/dev/null || break; sleep 0.2; done
wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf
