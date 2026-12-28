# Task 2: the routing test file: what each kind of alert must reach, one line each
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: route task2"
cat > /root/oncall/routes-test.txt <<'TXT'
# receivers (in order)   the alert's labels
pager-you,pager-jo       alertname=ShopDownFromCustomer severity=critical service=shop customer=cust1
pager-you,pager-jo       alertname=WebDown severity=critical service=shop target=web1
ticket                   alertname=DiskFilling severity=warning service=shop node=web1
ticket                   alertname=BGPPeerDown severity=warning service=network node=edge2
log                      alertname=LinkDown severity=info service=network node=core1
log                      alertname=Unknown
TXT
oncall-routes-test /root/oncall/routes-test.txt
