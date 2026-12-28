# Task 3: add the status alias to the portal; wait up to two minutes for the state lock if Sam holds it
. /root/infra/secrets/dns.env
cd /root/infra/live
grep -q '"status"' main.tf || sed -i 's/  aliases   = \["www"\]/  aliases   = ["www", "status"]/' main.tf
tofu apply -auto-approve -input=false -no-color -lock-timeout=2m
