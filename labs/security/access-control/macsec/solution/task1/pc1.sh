# Restart pc1's 802.1X supplicant so it logs in again as alice (Gitea #140)
pkill wpa_supplicant 2>/dev/null; sleep 1
wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf
