# alice's phone plays the keypad tones as sound into every call, instead of her 440 Hz test tone
sed -i 's#^--play-file .*#--play-file /root/dtmf-1234.wav#' /etc/pyite/phone.cfg
phone restart
