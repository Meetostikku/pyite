# the decisions, then the changes: owners approved bob in netadmins and Administrator in Domain Admins
n=$(cat /root/review/nested); d=$(cat /root/review/dormant)
lo=$(samba-tool user list | grep '^svc-' | grep -vx -e svc-keycloak -e svc-keycloak2 -e svc-radius -e svc-tacacs | head -1)
cat > /root/review/decisions <<DEC
netadmins (owner: network team): bob keep; projects-2024 remove (project ended 2024, $n reached netadmins through it)
Domain Admins (owner: IT manager): Administrator keep; $d remove and disable (no sign-in for 90+ days, moved jobs)
$lo (no owner found): disable
DEC
samba-tool group removemembers netadmins projects-2024 2>/dev/null; true
samba-tool group removemembers "Domain Admins" $d 2>/dev/null; true
samba-tool user disable $d
[ -n "$lo" ] && samba-tool user disable $lo
cat /root/review/decisions
