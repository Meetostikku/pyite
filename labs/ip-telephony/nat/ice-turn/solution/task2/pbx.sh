# Task 2: the PBX does ICE with alice's phone
python3 - <<'PY'
p = "/etc/asterisk/pjsip.conf"
s = open(p).read()
if "ice_support=yes" not in s:
    s = s.replace("[1001](phone)\n", "[1001](phone)\nice_support=yes\n")
    open(p, "w").write(s)
PY
asterisk -rx "module reload res_pjsip.so"
sleep 2
