#!/bin/bash
# alice: a SIP phone (pjsua) for number 1001, registered to the PBX at 10.0.10.10. `phone` drives it.
# Her phone came from a European supplier: it offers G.711 A-law (PCMA) and nothing else.
ip addr add 10.0.1.11/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.1.1
mkdir -p /root/answers /etc/pyite
# keypad tones as sound, for the in-band test in 02-dtmf: 1 s of silence, then 1 2 3 4 as dual tones
# (100 ms each, 100 ms apart; the frequency pairs of ITU-T Q.23), then silence
( cd /tmp && t() { sox -n -r 8000 -c 1 -b 16 d$1.wav synth 0.1 sine $2 synth 0.1 sine mix $3 vol 0.4; }
  t 1 697 1209; t 2 697 1336; t 3 697 1477; t 4 770 1209
  sox -n -r 8000 -c 1 -b 16 gap.wav trim 0 0.1; sox -n -r 8000 -c 1 -b 16 lead.wav trim 0 1
  sox -n -r 8000 -c 1 -b 16 tail.wav trim 0 8
  sox lead.wav d1.wav gap.wav d2.wav gap.wav d3.wav gap.wav d4.wav tail.wav /root/dtmf-1234.wav
  rm -f d?.wav gap.wav lead.wav tail.wav )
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
--dis-codec PCMU
--dis-codec G722
--dis-codec GSM
--dis-codec iLBC
--dis-codec speex
--dis-codec L16
--dis-codec AMR
--dis-codec opus
--add-codec PCMA
--no-vad
--no-tcp
--use-cli
--log-file /var/log/phone.log
--log-level 5
--app-log-level 1
CFG
phone start
