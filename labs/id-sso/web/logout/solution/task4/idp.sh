# dave has left: disable him, and end any session he still has
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
id=$(kcadm.sh get users -r harbor -q username=dave -q exact=true --fields id --format csv --noquotes)
kcadm.sh update "users/$id" -r harbor -s enabled=false
kcadm.sh create "users/$id/logout" -r harbor >/dev/null 2>&1 || true
