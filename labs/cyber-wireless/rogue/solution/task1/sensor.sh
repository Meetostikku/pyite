#!/bin/sh
# Task 1 (sensor): learn the one authorised AP from a scan and write the WIDS allowlist. The corporate
# AP is the pyite-corp network that uses WPA2 (RSN); the evil twin advertises pyite-corp but OPEN, so
# requiring RSN picks the genuine one even if the twin is already on the air.
mkdir -p /root/wids
ip link set wlan0 up 2>/dev/null
timeout 15 iw dev wlan0 scan > /tmp/base.txt 2>/dev/null
BSSID=$(awk '
  /^BSS /   { if(b!=""&&s=="pyite-corp"&&rsn){print b; exit} b=$2; sub(/\(.*/,"",b); s=""; rsn=0 }
  /SSID:/   { x=$0; sub(/.*SSID:[[:space:]]?/,"",x); s=x }
  /RSN:/    { rsn=1 }
  END       { if(b!=""&&s=="pyite-corp"&&rsn) print b }
' /tmp/base.txt | tr 'A-F' 'a-f' | head -1)
cat > /root/wids/authorised.yaml <<YAML
# Authorised access points for the corporate WLAN (written from a trusted baseline scan).
ssid: pyite-corp
security: WPA2
access_points:
  - bssid: "${BSSID}"
    channel: 6
YAML
echo "authorised AP recorded: ${BSSID}"
