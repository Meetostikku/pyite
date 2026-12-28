# Task 4: the checklist as a script; every line is PASS or FAIL, one item on one router
cat > /root/check-devices.sh <<'SH'
#!/bin/bash
# check-devices.sh: hold r1 and r2 to /root/checklist.txt, from noc, the way an auditor would
r() { if eval "$2" >/dev/null 2>&1; then echo "PASS $1"; else echo "FAIL $1"; fi; }
v3() { snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass -t 2 -r 1 "$1" sysName.0; }
v2() { snmpget -v2c -c public -t 1 -r 0 "$1" sysName.0; }
# r1, SR Linux: ask the router itself over SSH
r "r1 1 ssh with a key" 'ssh -n -o BatchMode=yes r1 "show version" | grep -q "Software Version"'
r "r1 2 banner"          'ssh -n r1 "info from running /system banner login-banner" | grep -q "Authorized use only"'
r "r1 3 remote logging"  'grep -q "from 192.168.2.1: <" /var/log/remote.log'
r "r1 4 ntp"             'ssh -n r1 "info from state /system ntp synchronized" | grep -q 192.168.2.10'
r "r1 5 snmpv3 only"     'v3 192.168.2.1 && ! v2 192.168.2.1'
r "r1 6 spare port off"  'ssh -n r1 "info from running /interface ethernet-1/2 admin-state" | grep -q disable'
# r2, FRR on Linux: the Linux daemons and FRR's own config
r "r2 1 ssh keys only"   'ssh -n -o BatchMode=yes -o PubkeyAuthentication=no root@r2 true 2>&1 | grep -q "Permission denied (publickey)"'
r "r2 1 no root login"   '! ssh -n -o BatchMode=yes root@r2 true'
r "r2 2 banner"          'ssh -n r2 true 2>&1 | grep -q "Authorized use only"'
r "r2 3 remote logging"  'grep -q "from 192.168.3.1: <" /var/log/remote.log'
r "r2 4 ntp"             'ssh -n r2 "chronyc -n sources" | grep -q "^\^\* 192.168.3.10"'
r "r2 5 snmpv3 only"     'v3 192.168.3.1 && ! v2 192.168.3.1'
r "r2 6 spare port off"  'ssh -n r2 "ip -br link show eth2" | grep -q DOWN'
SH
chmod +x /root/check-devices.sh
