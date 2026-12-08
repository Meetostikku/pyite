ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
# --- RADIUS (FreeRADIUS): r1 is a client with a shared secret; bob is a central account
cat >> /etc/raddb/clients.conf <<'CONF'
client r1 {
	ipaddr = 192.168.2.1
	secret = lab-radius-secret
	require_message_authenticator = no
}
CONF
sed -i '1i bob Cleartext-Password := "bob-lab-pass"\n\tTimetra-Profile := "viewer"\n' /etc/raddb/mods-config/files/authorize
sed -i 's/^\tauth = no/\tauth = yes/' /etc/raddb/radiusd.conf
# the image's EAP module needs TLS certificates this lab doesn't use; without them radiusd won't start
rm -f /etc/raddb/mods-enabled/eap
radiusd
# --- PTP helpers for this lab. Read them: cat /usr/local/bin/ptp4l /usr/local/bin/ptp-run
# All lab nodes share one Linux kernel, so they share one clock. ptp4l here must measure, never
# steer it (that would change the time of the whole VM). This wrapper takes away the right to set
# the clock (CAP_SYS_TIME) and runs ptp4l with free_running 1: it measures and reports only.
cat > /usr/local/bin/ptp4l <<'PY'
#!/usr/bin/env python3
import ctypes, os, sys
libc = ctypes.CDLL(None, use_errno=True)
PR_CAPBSET_DROP, CAP_SYS_TIME = 24, 25
if libc.prctl(PR_CAPBSET_DROP, CAP_SYS_TIME, 0, 0, 0) != 0:
    sys.exit("ptp4l wrapper: cannot drop CAP_SYS_TIME, refusing to run")
os.execv("/usr/sbin/ptp4l", ["ptp4l", "--free_running", "1"] + sys.argv[1:])
PY
chmod +x /usr/local/bin/ptp4l
# ptp-run CONFIG: (re)start ptp4l in the background with that config, logging to /var/log/ptp4l.log.
# It also tells ptp4l its own time is trustworthy (SYNCHRONIZATION_UNCERTAIN_NP 0): a free-running
# ptp4l reports its port as SLAVE only then.
cat > /usr/local/bin/ptp-run <<'SH'
#!/bin/sh
pids=$(pidof ptp4l) && kill $pids && sleep 1
echo "starting: ptp4l -f $1 -m   (log: /var/log/ptp4l.log)"
setsid /usr/local/bin/ptp4l -f "$1" -m >/var/log/ptp4l.log 2>&1 </dev/null &
sleep 1
pmc -u -b 0 "SET SYNCHRONIZATION_UNCERTAIN_NP 0" >/dev/null 2>&1
SH
chmod +x /usr/local/bin/ptp-run
mkdir -p /etc/ptp
# --- PTP: noc is the site's grandmaster, locked to its (pretend) satellite receiver: clockClass 6
cat > /etc/ptp/noc.cfg <<'CFG'
[global]
time_stamping       software
priority1           100
clockClass          6
[eth1]
CFG
ptp-run /etc/ptp/noc.cfg
