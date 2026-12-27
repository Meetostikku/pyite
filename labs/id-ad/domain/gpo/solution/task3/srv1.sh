# SSSD's AD access provider, GPO-based access control in permissive mode: evaluated and logged, not enforced
sed -i 's/^access_provider = simple$/access_provider = ad/; /^simple_allow_groups/d' /etc/sssd/sssd.conf
grep -q '^ad_gpo_access_control' /etc/sssd/sssd.conf || echo 'ad_gpo_access_control = permissive' >> /etc/sssd/sssd.conf
sed -i 's/^ad_gpo_access_control = .*/ad_gpo_access_control = permissive/' /etc/sssd/sssd.conf
systemctl restart sssd
for i in $(seq 40); do id alice@ad.harbor.test >/dev/null 2>&1 && break; sleep 3; done
sssctl user-checks -a acct -s sshd dave@ad.harbor.test </dev/null >/dev/null 2>&1; true
