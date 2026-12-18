#!/bin/bash
# alice: the branch office's SIP phone (pjsua), number 1001, behind the branch router's NAT.
ip addr add 192.168.1.11/24 dev eth1; ip link set eth1 up
ip route replace default via 192.168.1.1
mkdir -p /root/answers /etc/pyite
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
--auto-update-nat 0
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
