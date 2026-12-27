#!/bin/bash
# srv: a host on 10.0.0.0/24 with a softphone (pjsua, number 1002) and iperf3 servers. `phone` drives the
# softphone; it calls the other site's phone directly, without a PBX: phone call sip:1001@10.1.0.10
ip addr add 10.0.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.0.1
mkdir -p /etc/pyite
cat > /etc/pyite/phone.cfg <<'CFG'
--id sip:1002@10.0.0.10
--local-port 5060
--rtp-port 4000
--null-audio
--auto-answer 200
--play-file /usr/share/sounds/pyite/tone-1002.wav
--auto-play
--add-codec PCMU
--no-vad
--no-tcp
--use-cli
--log-file /var/log/phone.log
--log-level 5
--app-log-level 1
CFG
phone start >/dev/null
# iperf3 servers: 5201 and 5202 for bulk transfers (one test at a time each), 4100 for a voice-like UDP stream (the voice class is UDP 4000-4999)
iperf3 -s -D -p 5201
iperf3 -s -D -p 5202
iperf3 -s -D -p 4100
true
