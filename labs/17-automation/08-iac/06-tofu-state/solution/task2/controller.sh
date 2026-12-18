# Task 2: the 3 a.m. change by hand (once), then let OpenTofu find and undo the drift
source /root/iac/secrets/dns-key.env
[ -f /var/log/oncall.log ] || /opt/oncall/dns-hotfix.sh
cd /root/iac/tofu
tofu plan -no-color -input=false
tofu apply -no-color -input=false -auto-approve
