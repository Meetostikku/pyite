# Ticket 3: the inventory file's content includes timestamp(), which is different at every plan, and a change of
# content replaces a local_file. Take it out, apply once, and the plan is empty from then on.
. /root/infra/secrets/dns.env
sed -i '/generated = timestamp()/d' /root/infra/modules/service/main.tf
cd /root/infra/live
tofu init -input=false -no-color >/dev/null
tofu apply -auto-approve -input=false -no-color -lock-timeout=60s
tofu plan -input=false -no-color -detailed-exitcode -lock-timeout=60s >/dev/null; echo "plan exit $?"
