# the contractor: one group (contractors), and an account that expires on the day the contract ends
d=$(awk -F, '$1=="join" && $2=="frank" {print $6}' /root/hr/today.csv)
n=$(( ( $(date -u -d "$d" +%s) - $(date -u -d "$(date -u +%F)" +%s) ) / 86400 ))
samba-tool user show frank >/dev/null 2>&1 || samba-tool user create frank Frank-2026 --userou=OU=Staff --given-name=Frank --surname=Harbor --mail-address=frank@harbor.test
samba-tool group listmembers contractors | grep -qx frank || samba-tool group addmembers contractors frank
samba-tool user setexpiry frank --days=$n
samba-tool user show frank --attributes=accountExpires
