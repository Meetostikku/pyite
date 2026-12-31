#!/bin/bash
# carol: a SIP phone (pjsua) for number 1003, registered to the PBX at 10.0.10.10. `phone` drives it.
# It rings (180 Ringing) and waits: answer with  phone cli "call answer 200"
ip addr add 10.0.3.13/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.3.1
mkdir -p /root/answers /etc/pyite
# carol's own test tone, 880 Hz (the image has 440 Hz for 1001 and 660 Hz for 1002)
sox -n -r 8000 -c 1 -b 16 /usr/share/sounds/pyite/tone-1003.wav synth 60 sine 880 vol 0.5
# --rereg-delay 5: if a REGISTER fails (the PBX still starting on a busy host), try again after 5 s
# instead of pjsua's default 300 s (PJSUA_REG_RETRY_INTERVAL), so the lab doesn't start unregistered (#2887).
cat > /etc/pyite/phone.cfg <<'CFG'
--id "Carol <sip:1003@10.0.10.10>"
--registrar sip:10.0.10.10
--realm *
--username 1003
--password carol-secret
--rereg-delay 5
--local-port 5060
--rtp-port 4000
--null-audio
--auto-answer 180
--play-file /usr/share/sounds/pyite/tone-1003.wav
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
