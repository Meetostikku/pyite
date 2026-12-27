#!/bin/sh
# Task 2: the "lost" laptop also uses its client certificate (it is still valid at this point).
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
network={
  ssid="pyite-ent"
  key_mgmt=WPA-EAP
  eap=TLS
  identity="laptop2"
  ca_cert="/etc/ssl/lab/ca.pem"
  client_cert="/etc/ssl/lab/laptop2.crt"
  private_key="/etc/ssl/lab/laptop2.key"
  domain_suffix_match="radius.lab"
  ieee80211w=1
}
CONF
pkill -x wpa_supplicant 2>/dev/null; for i in $(seq 50); do pgrep -x wpa_supplicant >/dev/null || break; sleep 0.2; done
ip link set wlan0 up 2>/dev/null || true
wpa_supplicant -B -i wlan0 -c /etc/wpa_supplicant/wpa.conf
