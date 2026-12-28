# the PBX listens for tones in alice's audio, and keeps her leg on G.711, which its detector can read
sed -i '/^\[1001\](phone)/,/^\[1001-auth\]/{/^dtmf_mode=/d;/^disallow=g722$/d}' /etc/asterisk/pjsip.conf
sed -i '/^\[1001\](phone)/a dtmf_mode=inband\ndisallow=g722' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
