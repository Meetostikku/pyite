#!/bin/bash
# alice: a SIP phone (pjsua) for number 1001, registered with the SIP proxy at 10.0.20.20. `phone` drives it.
ip addr add 10.0.1.11/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.1.1
mkdir -p /root/answers /etc/pyite
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Alice <sip:1001@10.0.20.20>"
--registrar sip:10.0.20.20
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
--no-vad
--no-tcp
--use-cli
--log-file /var/log/phone.log
--log-level 5
--app-log-level 1
CFG
phone start
