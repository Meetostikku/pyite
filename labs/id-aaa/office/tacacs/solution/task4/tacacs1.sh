# Task 4: noc1 may ask with its own key; the netviewer profile permits show commands and denies the rest
c=/etc/tac_plus-ng/tac_plus-ng.cfg
grep -q 'device noc1' $c || python3 -c '
p="/etc/tac_plus-ng/tac_plus-ng.cfg"; s=open(p).read()
s=s.replace("\tdevice dev1 {", "\tdevice noc1 {\n\t\taddress = 10.60.0.20\n\t\tkey = \"noc1-tacacs-secret\"\n\t}\n\tdevice dev1 {", 1)
s=s.replace("\t\t\t\tif (cmd == \"\") set priv-lvl = 1\n\t\t\t\tpermit\n", "\t\t\t\tif (cmd == \"\") {\n\t\t\t\t\tset priv-lvl = 1\n\t\t\t\t\tpermit\n\t\t\t\t}\n\t\t\t\tif (cmd =~ /^show /) permit\n\t\t\t\tdeny\n", 1)
open(p, "w").write(s)'
/usr/local/sbin/tac_plus-ng -P $c && { pkill -x tac_plus-ng; for i in $(seq 50); do pgrep -x tac_plus-ng >/dev/null || break; sleep 0.2; done; /usr/local/sbin/tac_plus-ng $c </dev/null; }
