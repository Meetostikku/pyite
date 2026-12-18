# office B: send 1XXX over the trunk to office A
sed -i '/^\[office\]/a ; 1XXX: a phone in office A, over the trunk\nexten => _1XXX,1,Dial(PJSIP/${EXTEN}@office-a,30)\n same => n,Hangup()' /etc/asterisk/extensions.conf
asterisk -rx "dialplan reload"
