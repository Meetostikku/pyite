# every phone: G.722 first, then G.711 u-law
sed -i 's/^allow=ulaw$/allow=g722,ulaw/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
