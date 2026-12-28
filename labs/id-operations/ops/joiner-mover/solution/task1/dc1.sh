# the new hire from today's HR list: an account in OU=Staff, and the groups of her role (helpdesk: staff, helpdesk)
cat /root/hr/today.csv
samba-tool user show erin >/dev/null 2>&1 || samba-tool user create erin Erin-2026 --userou=OU=Staff --given-name=Erin --surname=Harbor --mail-address=erin@harbor.test
for g in staff helpdesk; do samba-tool group listmembers $g | grep -qx erin || samba-tool group addmembers $g erin; done
samba-tool user show erin --attributes=memberOf
