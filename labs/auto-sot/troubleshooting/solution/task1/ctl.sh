# Ticket 1: the nightly job's token was deleted in the rotation (CHG-0463). Make the job a new one, with the web
# login (POST /api/users/tokens/provision/ is what NetBox's "Add a token" does for your own user), and put it in
# netbox.env.
sot-wait
. /root/sot/netbox.env
if ! curl -sf -m 10 -o /dev/null -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/devices/?limit=1"; then
  read -r user pw < /root/sot/web-login.txt
  t=$(jq -n --arg u "$user" --arg p "$pw" '{username: $u, password: $p, description: "nightly site.yml"}' \
      | curl -s -m 10 -H "Content-Type: application/json" -X POST "$NETBOX_URL/api/users/tokens/provision/" -d @- \
      | jq -r '"nbt_\(.key).\(.token)"')
  sed -i "s|^export NETBOX_TOKEN=.*|export NETBOX_TOKEN=$t|" /root/sot/netbox.env
fi
