#!/bin/sh
# sensor: our wireless intrusion detection sensor. wlan0 scans the air; mon0 (monitor, auto-up on
# channel 6) captures frames for the deauth check. The WIDS scripts are ours (read them: /opt/wids).
# Starting state: the scripts are present but the allowlist /root/wids/authorised.yaml is NOT written,
# so the WIDS cannot tell friend from foe yet. The lab's first task writes it.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
mkdir -p /opt/wids /root/wids
# --- our air-scan check: list every AP and classify it against the allowlist ---
cat > /opt/wids/scan-check.sh <<'WIDS'
#!/bin/sh
# Compare every access point on the air with the authorised list. Prints OK or ALERT lines.
AL=/root/wids/authorised.yaml
if [ ! -f "$AL" ]; then echo "ALERT no-allowlist: write /root/wids/authorised.yaml first"; exit 0; fi
CORP_SSID=$(sed -n 's/^ssid:[[:space:]]*//p' "$AL" | head -1)
CORP_SEC=$(sed -n 's/^security:[[:space:]]*//p' "$AL" | head -1)
ALLOWED=$(grep -oiE 'bssid:[[:space:]]*"?[0-9a-f:]{17}' "$AL" | grep -oiE '[0-9a-f:]{17}' | tr 'A-F' 'a-f')
ip link set wlan0 up 2>/dev/null
timeout 15 iw dev wlan0 scan > /tmp/scan.txt 2>/dev/null
# Flatten the scan to one "bssid|ssid|sec" line per BSS.
awk '
  /^BSS / { if(b!="") print b"|"s"|"(rsn?"WPA2":"OPEN"); b=tolower($2); sub(/\(.*/,"",b); s=""; rsn=0 }
  /^[[:space:]]*SSID:/ { sub(/^[[:space:]]*SSID:[[:space:]]?/,""); s=$0 }
  /RSN:/ { rsn=1 }
  END { if(b!="") print b"|"s"|"(rsn?"WPA2":"OPEN") }
' /tmp/scan.txt > /tmp/aps.txt
while IFS='|' read bssid ssid sec; do
  [ -z "$bssid" ] && continue
  if echo "$ALLOWED" | grep -qi "$bssid"; then
    if [ "$ssid" = "$CORP_SSID" ] && [ "$sec" = "$CORP_SEC" ]; then
      echo "OK authorised: $bssid $ssid ($sec)"
    else
      echo "ALERT downgrade: authorised AP $bssid now advertises $ssid ($sec), expected $CORP_SSID ($CORP_SEC)"
    fi
  elif [ "$ssid" = "$CORP_SSID" ]; then
    extra=""; [ "$sec" != "$CORP_SEC" ] && extra=" and weak security ($sec)"
    echo "ALERT evil-twin: unknown $bssid advertises corporate SSID $ssid$extra"
  elif [ "$sec" = "OPEN" ]; then
    echo "ALERT rogue-open: unknown open AP $bssid \"$ssid\""
  else
    echo "INFO neighbour: $bssid \"$ssid\" ($sec)"
  fi
done < /tmp/aps.txt
WIDS
chmod +x /opt/wids/scan-check.sh
# --- our deauth check: count deauthentication frames the monitor radio hears in a short window ---
cat > /opt/wids/deauth-check.sh <<'DEA'
#!/bin/sh
ip link set mon0 up 2>/dev/null
n=$(timeout 12 tcpdump -i mon0 -nn -c 200 'wlan[0] == 0xc0' 2>/dev/null | wc -l)
echo "deauth frames seen: $n"
[ "$n" -ge 5 ] && echo "ALERT deauth-burst: $n deauthentication frames" || echo "OK no deauth burst"
DEA
chmod +x /opt/wids/deauth-check.sh
