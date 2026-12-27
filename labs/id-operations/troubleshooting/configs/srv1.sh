# srv1: a Linux server in the domain (adcli, SSSD's AD provider), joined at lab start: domain users sign in over SSH with a password or a Kerberos ticket.
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'srv1\n' > /etc/hostname; hostname srv1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.22\tsrv1.ad.harbor.test srv1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.22/24 dev eth1
cat > /etc/krb5.conf <<'CONF'
includedir /var/lib/sss/pubconf/krb5.include.d/
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
CONF
for i in $(seq 150); do samba-tool domain info 10.60.0.11 >/dev/null 2>&1 && break; sleep 2; done
for i in $(seq 60); do samba-tool user show svc-tacacs -H ldap://10.60.0.11 -U administrator%Harbor-Admin-2026 >/dev/null 2>&1 && break; sleep 2; done
adcli testjoin --domain=ad.harbor.test >/dev/null 2>&1 ||
  echo 'Harbor-Admin-2026' | adcli join --stdin-password --domain=ad.harbor.test --domain-ou=OU=Servers,DC=ad,DC=harbor,DC=test -U administrator >/dev/null
cat > /etc/sssd/sssd.conf <<'CONF'
[sssd]
domains = ad.harbor.test
services = nss, pam

[domain/ad.harbor.test]
id_provider = ad
access_provider = ad
ad_domain = ad.harbor.test
krb5_realm = AD.HARBOR.TEST
ldap_id_mapping = true
use_fully_qualified_names = true
fallback_homedir = /home/%u@%d
default_shell = /bin/bash
ad_gpo_access_control = permissive
cache_credentials = true
CONF
chmod 600 /etc/sssd/sssd.conf
systemctl enable sssd >/dev/null 2>&1; systemctl restart sssd
for i in $(seq 40); do id alice@ad.harbor.test >/dev/null 2>&1 && break; sleep 3; done
printf 'GSSAPIAuthentication yes\n' > /etc/ssh/sshd_config.d/gssapi.conf
# lab plumbing: the lab's probes and checks fail to sign in on purpose, many times a minute; OpenSSH's penalty
# for failing sources (PerSourcePenalties, sshd_config(5)) would lock ws1 out, so it is off on this lab server
printf 'PerSourcePenalties no\n' > /etc/ssh/sshd_config.d/lab-probes.conf
systemctl enable ssh >/dev/null 2>&1; systemctl restart ssh
# lab plumbing: this lab's starting state, and the office's audit sent to log1
id dave >/dev/null 2>&1 || { useradd -m -s /bin/bash -c "Dave (migration)" dave; echo 'dave:Dave-2026' | chpasswd; }
echo 'auth,authpriv.* @@log1.ad.harbor.test:514' > /etc/rsyslog.d/90-office.conf
systemctl enable --now rsyslog >/dev/null 2>&1
true
