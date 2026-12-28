# Ticket 2: r2's maintenance silence matched service=web1, which every alert on web1's paths carries, r3's
# LinkDown too. Expire it and silence what the maintenance was for: r2's own alerts.
A=--alertmanager.url=http://127.0.0.1:9093
for id in $(amtool $A silence query -q service=web1); do
  amtool $A silence query -o json | jq -e --arg id "$id" '.[] | select(.id == $id) | .matchers | map(.name) | index("router") | not' >/dev/null \
    && amtool $A silence expire "$id"
done
amtool $A silence query -q router=r2 | grep -q . || \
  amtool $A silence add router=r2 --duration=48h --author=noc --comment="r2 maintenance: replacing r2's power supply" >/dev/null
amtool $A silence query
