#!/bin/bash
# alice: a SIP phone (pjsua) for number 1001 on the branch voice LAN, registered to the PBX at head
# office (10.0.10.10) across the WAN. `phone` drives it. Nothing marks its packets yet.
ip addr add 10.0.1.11/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.1.1
mkdir -p /root/answers /etc/pyite
# G.711 u-law only: with every codec pjsua knows, the INVITE with credentials outgrows 1300 bytes and
# pjsua would switch to TCP (RFC 3261 §18.1.1), which this phone doesn't run
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Alice <sip:1001@10.0.10.10>"
--registrar sip:10.0.10.10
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
phone start
