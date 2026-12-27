#!/bin/sh
# Task 1: make alice's laptop verify the RADIUS server before it trusts it.
# ca_cert pins the issuer to the lab CA: the twin's self-signed certificate is not signed by it, so the
# tunnel is refused — this is what stops THIS twin (it copied the name CN=radius.lab, so a name check
# alone would pass). domain_suffix_match pins the server's name to radius.lab as defense in depth,
# catching a twin that presents a certificate from some other CA under a different name.
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
network={
  ssid="pyite-ent"
  key_mgmt=WPA-EAP
  eap=PEAP
  identity="alice"
  password="alice-lab-pass"
  phase2="auth=MSCHAPV2"
  ca_cert="/etc/ssl/lab/ca.pem"
  domain_suffix_match="radius.lab"
  ieee80211w=1
}
CONF
# Re-associate to the real AP with the fixed config.
pkill -x wpa_supplicant 2>/dev/null; for i in $(seq 50); do pgrep -x wpa_supplicant >/dev/null || break; sleep 0.2; done
ip link set wlan0 up 2>/dev/null || true
wpa_supplicant -B -i wlan0 -c /etc/wpa_supplicant/wpa.conf
