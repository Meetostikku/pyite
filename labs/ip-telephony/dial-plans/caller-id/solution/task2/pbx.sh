# the office trusts carrier-a (only): send it the caller's identity even when the caller withholds it
grep -q '^trust_id_outbound=yes$' /etc/asterisk/pjsip.conf || sed -i '/^\[carrier-a\](trunk)$/a trust_id_outbound=yes' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so" >/dev/null
# 141 in front of a number: the same call, with the caller ID withheld (presentation prohibited)
grep -q '^exten => _141\.,' /etc/asterisk/extensions.conf || python3 - <<'PY'
path = "/etc/asterisk/extensions.conf"
conf = open(path).read()
block = """; 141 and the number: the same call with the caller ID withheld
exten => _141.,1,Set(CALLERID(pres)=prohib)
 same => n,Goto(${EXTEN:3},1)

"""
open(path, "w").write(conf.replace("[from-carrier]", block + "[from-carrier]", 1))
PY
asterisk -rx "dialplan reload" >/dev/null
