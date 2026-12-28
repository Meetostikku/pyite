#!/bin/sh
# Ticket 1: laptop3 speaks WPA2 only, and pyite-devices is SAE only with PMF required, so laptop3 has no
# network it can join. Keep pyite-devices as it is; add a third SSID for legacy devices, WPA2-Personal,
# bridged to VLAN 40 (br40), which r1 already limits to srv1's web service. Record the risk.
# The passphrase is a lab-local test value.
grep -q '^bss=wlan0_2' /etc/hostapd/ap1.conf || cat >> /etc/hostapd/ap1.conf <<'CONF'

# ---- third SSID: legacy devices that can't do WPA3 (risk R-02), WPA2-Personal, VLAN 40
bss=wlan0_2
bridge=br40
ctrl_interface=/var/run/hostapd
ssid=pyite-legacy
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
ieee80211w=1
wpa_passphrase=legacy-lab-pass-2026
CONF
grep -q '^R-02' /root/wifi-plan/risks.txt || cat >> /root/wifi-plan/risks.txt <<'RISK'

R-02  pyite-legacy: WPA2-Personal for devices that can't do WPA3 (laptop3). A captured handshake can be
      guessed offline, and without PMF the devices can be knocked off.
      Mitigation: its own SSID and VLAN 40, which reaches srv1's web service only; a long passphrase.
      Until: laptop3 is replaced (end of next quarter). Owner: network team.
RISK
pkill -x hostapd; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd /etc/hostapd/ap1.conf >> /var/log/hostapd.log 2>&1 </dev/null &
sleep 3
