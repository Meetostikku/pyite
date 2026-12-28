# GPO-based access control enforced
sed -i 's/^ad_gpo_access_control = .*/ad_gpo_access_control = enforcing/' /etc/sssd/sssd.conf
systemctl restart sssd
for i in $(seq 40); do id alice@ad.harbor.test >/dev/null 2>&1 && break; sleep 3; done
for u in alice dave; do sssctl user-checks -a acct -s sshd $u@ad.harbor.test </dev/null >/dev/null 2>&1; done; true
