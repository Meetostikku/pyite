# back up the realm's clients, groups and roles; delete batch1; restore it from the backup; give it its secret again
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
grep -q '"clientId" : "batch1"' /root/harbor-backup.json 2>/dev/null || \
  kcadm.sh create "partial-export?exportClients=true&exportGroupsAndRoles=true" -r harbor -o > /root/harbor-backup.json
id=$(kcadm.sh get clients -r harbor -q clientId=batch1 --fields id --format csv --noquotes)
[ -n "$id" ] && kcadm.sh delete "clients/$id" -r harbor
kcadm.sh create partialImport -r harbor -s ifResourceExists=SKIP -o -f /root/harbor-backup.json >/dev/null
id=$(kcadm.sh get clients -r harbor -q clientId=batch1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s secret=batch1-Lab-Secret-2026
