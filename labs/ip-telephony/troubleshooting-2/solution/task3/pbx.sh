# alice's phone sends digits as RFC 4733 telephone events, like every phone here: drop her endpoint's
# dtmf_mode=info override so the template's rfc4733 applies
sed -i '/^\[1001\](phone)/,/^\[1001-auth\]/ {/^dtmf_mode=info/d}' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
