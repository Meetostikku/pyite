# a mailbox per phone, and the dial plan: ring for 10 s, then the "unavailable" greeting and the recording
cat > /etc/asterisk/voicemail.conf <<'CONF'
[general]
format=wav

[office]
1001 => 7305,Alice
1002 => 4826,Bob
1003 => 9174,Carol
CONF
cat > /etc/asterisk/extensions.conf <<'CONF'
[office]
; 1001 to 1003 ring the phone registered for that number for up to 10 s; then its voicemail
exten => _100X,1,NoOp(call from ${CALLERID(all)} to ${EXTEN})
 same => n,Dial(PJSIP/${EXTEN},10)
 same => n,NoOp(DIALSTATUS=${DIALSTATUS})
 same => n,VoiceMail(${EXTEN}@office,u)
 same => n,NoOp(VMSTATUS=${VMSTATUS})
 same => n,Hangup()
; 600: echo test, everything you send comes straight back
exten => 600,1,Answer()
 same => n,Echo()
CONF
asterisk -rx "module reload app_voicemail.so" >/dev/null
asterisk -rx "dialplan reload" >/dev/null
