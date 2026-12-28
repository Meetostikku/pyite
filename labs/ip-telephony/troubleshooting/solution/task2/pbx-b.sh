# pbx-b: the trunk to office A uses the company's codec, G.711 u-law
sed -i '/^\[office-a\]$/,/^\[/{s/^allow=alaw$/allow=ulaw/}' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
