# dc2 must answer before dc1 goes: Task 3 asks which KDC answers while dc1 is down (#1789)
for i in $(seq 30); do samba-tool domain info 10.40.0.12 >/dev/null 2>&1 && break; sleep 2; done
samba-tool domain info 10.40.0.12 >/dev/null 2>&1 || { echo "dc2 doesn't answer (samba-tool domain info 10.40.0.12)"; exit 1; }
systemctl stop samba-ad-dc
sleep 2
