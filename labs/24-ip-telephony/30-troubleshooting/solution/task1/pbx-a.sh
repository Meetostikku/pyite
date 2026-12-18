# pbx-a: 1001's password is the one alice's phone was re-provisioned with
sed -i 's/^password=alice-secret$/password=alice-2026-q4/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
