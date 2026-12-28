# the realm role admin for everyone in the group ops (the directory's group, through the mapper)
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh get-roles -r harbor --gname ops 2>/dev/null | grep -q '"name" : "admin"' || kcadm.sh add-roles -r harbor --gname ops --rolename admin
