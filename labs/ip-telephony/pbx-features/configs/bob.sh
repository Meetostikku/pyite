#!/bin/bash
# bob: a SIP phone (pjsua) for number 1002, registered to the PBX at 10.0.10.10. `phone` drives it.
# It rings (180 Ringing) and waits: answer with  phone cli "call answer 200"
ip addr add 10.0.2.12/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.2.1
mkdir -p /root/answers /etc/pyite
# --rereg-delay 5: if a REGISTER fails (the PBX still starting on a busy host), try again after 5 s
# instead of pjsua's default 300 s (PJSUA_REG_RETRY_INTERVAL), so the lab doesn't start unregistered (#2887).
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Bob <sip:1002@10.0.10.10>"
--registrar sip:10.0.10.10
--realm *
--username 1002
--password bob-secret
--rereg-delay 5
--local-port 5060
--rtp-port 4000
--null-audio
--auto-answer 180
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
