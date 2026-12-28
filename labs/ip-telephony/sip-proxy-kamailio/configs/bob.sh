#!/bin/bash
# bob: a SIP phone (pjsua) for number 1002, registered with the SIP proxy at 10.0.20.20. `phone` drives it.
ip addr add 10.0.2.12/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.2.1
mkdir -p /root/answers /etc/pyite
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Bob <sip:1002@10.0.20.20>"
--registrar sip:10.0.20.20
--realm *
--username 1002
--password bob-secret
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
phone start
