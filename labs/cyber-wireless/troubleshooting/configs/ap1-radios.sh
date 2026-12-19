#!/bin/sh
# ap1's hostapd, started once the radio wlan0 is in place. One hostapd runs every SSID of this radio:
# the first block is wlan0 (pyite-staff); each bss= line starts another SSID on its own interface.
# The RADIUS secret and the passwords are lab-local test values.
cat > /etc/hostapd/ap1.conf <<'CONF'
# ---- radio and the first SSID: staff, WPA2-Enterprise (802.1X with the RADIUS server)
interface=wlan0
bridge=br10
driver=nl80211
ctrl_interface=/var/run/hostapd
logger_stdout=-1
logger_stdout_level=1
hw_mode=g
channel=6
ssid=pyite-staff
wpa=2
wpa_key_mgmt=WPA-EAP
rsn_pairwise=CCMP
ieee80211w=1
ieee8021x=1
own_ip_addr=192.168.30.30
nas_identifier=ap1
auth_server_addr=192.168.30.10
auth_server_port=1812
auth_server_shared_secret=lab-radius-secret

# ---- second SSID: office devices, WPA3-Personal (SAE only, PMF required)
bss=wlan0_1
bridge=br20
ctrl_interface=/var/run/hostapd
ssid=pyite-devices
wpa=2
wpa_key_mgmt=SAE
rsn_pairwise=CCMP
ieee80211w=2
sae_password=devices-lab-pass
CONF
: > /var/log/hostapd.log
hostapd /etc/hostapd/ap1.conf >> /var/log/hostapd.log 2>&1 </dev/null &
sleep 2
