#!/bin/bash
# alice: a desk phone (pjsua, number 1001) with a two-port switch inside, like a real desk phone:
#   eth1: the phone's network port, to sw1     eth2: its PC port, where pc1 plugs in
# The phone's firmware (/usr/local/sbin/phone-firmware) listens to LLDP-MED on eth1. Until the switch
# names a voice VLAN, the phone uses the untagged (data) VLAN like any PC.
mkdir -p /root/answers /etc/pyite /usr/local/sbin
ip link add br0 type bridge vlan_filtering 1 stp_state 0 2>/dev/null
for p in eth1 eth2; do ip link set "$p" master br0; ip link set "$p" up; done
ip link set br0 up
# the phone's settings menu; pc_voice_vlan_access=1 lets the PC port reach the voice VLAN too
cat > /etc/pyite/firmware.conf <<'CONF'
pc_voice_vlan_access=1
CONF
# G.711 u-law only, UDP only (as in the other telephony labs)
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Alice <sip:1001@10.0.50.10>"
--registrar sip:10.0.50.10
--realm *
--username 1001
--password alice-secret
--local-port 5060
--rtp-port 4000
--null-audio
--auto-answer 200
--play-file /usr/share/sounds/pyite/tone-1001.wav
--auto-play
--add-codec PCMU
--dis-codec speex
--dis-codec iLBC
--dis-codec GSM
--dis-codec G722
--dis-codec PCMA
--no-vad
--no-tcp
--use-cli
--log-file /var/log/phone.log
--log-level 5
--app-log-level 1
CFG
cat > /usr/local/sbin/phone-firmware <<'FW'
#!/bin/bash
# phone-firmware: what a desk phone's firmware does with LLDP-MED, written as a script you can read.
# A real phone does this in its firmware; the steps are the same:
#   1. announce itself in LLDP as an LLDP-MED endpoint (class III: a phone)
#   2. read the switch's network policy for the "voice" application: VLAN, priority (PCP) and DSCP
#   3. no policy: use the untagged VLAN. A policy: tag its own traffic with that VLAN, mark its voice
#      with that priority and DSCP, ask DHCP for an address there, and register from it
#   4. keep the PC port's access to the voice VLAN as the settings say (pc_voice_vlan_access)
LOG=/var/log/firmware.log CONF=/etc/pyite/firmware.conf
log() { echo "$(date +%T) $*" >> "$LOG"; }
policy() {   # the voice policy alice's switch port sends: "vid pcp dscp tagged", or nothing
  lldpcli -f keyvalue show neighbors details ports eth1 2>/dev/null | awk -F= '
    /lldp-med\.policy\.apptype=/ { voice = ($2 == "Voice") }
    voice && /policy\.vlan\.vid=/ { vid = $2 } voice && /policy\.pcp=/ { pcp = $2 }
    voice && /policy\.dscp=/ { dscp = $2 } END { if (vid != "") print vid, pcp, dscp }'
}
dhcp() { udhcpc -i "$1" -x hostname:alice -q -n -t 4 -T 2 >> "$LOG" 2>&1; }
pkill lldpd 2>/dev/null; for i in $(seq 50); do pgrep -x lldpd >/dev/null || break; sleep 0.2; done
lldpd -i -M 3 -I eth1 >/dev/null 2>&1       # announce: an LLDP-MED class III endpoint (-i: no inventory)
voice=""
for i in $(seq 1 6); do [ -n "$(policy)" ] && break; sleep 1; done
while :; do
  read -r vid pcp dscp <<<"$(policy)"
  if [ -n "$vid" ] && [ "$vid" != "$voice" ]; then
    log "LLDP-MED voice policy: VLAN $vid, priority $pcp, DSCP $dscp"
    ip link add link br0 name "br0.$vid" type vlan id "$vid" egress-qos-map "5:$pcp" 2>/dev/null
    bridge vlan add dev br0 vid "$vid" self; bridge vlan add dev eth1 vid "$vid"
    ip link set "br0.$vid" up
    nft -f - <<NFT
table inet phone
delete table inet phone
table inet phone {
  chain out {
    type filter hook output priority 0; policy accept;
    udp sport 4000-4099 ip dscp set $dscp meta priority set 0:5 comment "voice (RTP): DSCP $dscp, priority 5 -> PCP $pcp"
  }
}
NFT
    ip addr flush dev br0; voice=$vid
    dhcp "br0.$vid" && log "address in the voice VLAN: $(ip -4 -br addr show dev br0.$vid | awk '{print $3}')"
    phone stop >/dev/null; sleep 1; phone start >/dev/null; log "phone restarted, registering from VLAN $vid"
  elif [ -z "$voice" ] && ! ip -4 addr show dev br0 | grep -q inet; then
    log "no LLDP-MED voice policy: using the untagged VLAN"
    dhcp br0 && log "address in the untagged VLAN: $(ip -4 -br addr show dev br0 | awk '{print $3}')"
    pgrep -x pjsua >/dev/null || { phone start >/dev/null; log "phone started"; }
  fi
  if [ -n "$voice" ]; then   # the PC port: in the voice VLAN or not, as the settings say
    if grep -q '^pc_voice_vlan_access=1' "$CONF"; then bridge vlan add dev eth2 vid "$voice"
    else bridge vlan del dev eth2 vid "$voice" 2>/dev/null; fi
  fi
  sleep 2
done
FW
chmod +x /usr/local/sbin/phone-firmware
setsid /usr/local/sbin/phone-firmware </dev/null >/dev/null 2>&1 &
