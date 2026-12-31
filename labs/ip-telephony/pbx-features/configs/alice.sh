#!/bin/bash
# alice: a SIP phone (pjsua) for number 1001, registered to the PBX at 10.0.10.10. `phone` drives it.
ip addr add 10.0.1.11/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.1.1
mkdir -p /root/answers /etc/pyite
# --rereg-delay 5: if a REGISTER fails (the PBX still starting on a busy host), try again after 5 s
# instead of pjsua's default 300 s (PJSUA_REG_RETRY_INTERVAL), so the lab doesn't start unregistered (#2887).
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Alice <sip:1001@10.0.10.10>"
--registrar sip:10.0.10.10
--realm *
--username 1001
--password alice-secret
--rereg-delay 5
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
