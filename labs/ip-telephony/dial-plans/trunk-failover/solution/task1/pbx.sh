# national calls: try carrier-a first; if it refuses (503: CONGESTION) or can't be used (CHANUNAVAIL),
# send the same E.164 number to carrier-b
python3 - <<'PY'
import re
path = "/etc/asterisk/extensions.conf"
conf = open(path).read()
block = r"""exten => _0[1-9]XXXXXXXXX,1,Set(NUM=+44${EXTEN:1})
 same => n,Dial(PJSIP/${NUM}@carrier-a,30)
 same => n,NoOp(carrier-a: DIALSTATUS=${DIALSTATUS})
 same => n,GotoIf($["${DIALSTATUS}" = "CONGESTION" | "${DIALSTATUS}" = "CHANUNAVAIL"]?backup)
 same => n,Hangup()
 same => n(backup),Dial(PJSIP/${NUM}@carrier-b,30)
 same => n,NoOp(carrier-b: DIALSTATUS=${DIALSTATUS})
 same => n,Hangup()
"""
conf = re.sub(r"exten => _0\[1-9\]XXXXXXXXX,1,.*?\n(?=\n)", lambda m: block, conf, count=1, flags=re.S)
open(path, "w").write(conf)
PY
asterisk -rx "dialplan reload"
