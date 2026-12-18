# Task 3: the PBX sends alice an OPTIONS request every 10 seconds, inside nat1's 20-second timeout
python3 - <<'PY'
p = "/etc/asterisk/pjsip.conf"
s = open(p).read()
if "qualify_frequency=10" not in s:
    s = s.replace("[1001]\ntype=aor\n", "[1001]\ntype=aor\nqualify_frequency=10\n")
    open(p, "w").write(s)
PY
asterisk -rx "module reload res_pjsip.so"
sleep 2
