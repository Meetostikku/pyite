# Task 1: the management baseline for routers, one line per item: what, the control, how to check from noc
cat > /root/checklist.txt <<'LIST'
1. SSH only, with keys; no password logins and no direct root login (AC-17(2), IA-2): ssh -o PubkeyAuthentication=no is refused with only publickey offered
2. A login banner with the approved notice before every login (AC-8): ssh shows "Authorized use only"
3. Logs sent to the central log server noc (AU-4(1), AU-9(2)): noc's /var/log/remote.log has lines from the router
4. Time from the lab's NTP server noc (AU-8, SC-45(1)): the router says it is synchronised to noc
5. SNMPv3 with authentication and privacy only; no community strings (SC-8, IA-3): snmpget -v3 answers and -v2c -c public doesn't
6. Unused interfaces administratively down (CM-7): the spare interface reads disable or DOWN
LIST
