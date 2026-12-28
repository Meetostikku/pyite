#!/bin/bash
# bob: a SIP phone (pjsua) for number 2001, registered to office B's PBX at 10.0.20.10.
# Re-provisioned Monday with this quarter's password. `phone` drives it.
ip addr add 10.0.2.12/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.2.1
mkdir -p /root/answers /etc/pyite
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Bob <sip:2001@10.0.20.10>"
--registrar sip:10.0.20.10
--realm *
--username 2001
--password bob-2026-q4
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
