# ws1: a staff workstation: kinit and ssh for srv1, pyite-sso-walk (a scripted browser) for the web apps.
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'ws1\n' > /etc/hostname; hostname ws1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.31\tws1.ad.harbor.test ws1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.31/24 dev eth1
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
CONF
mkdir -p /root/.ssh; printf 'Host *.ad.harbor.test\n    GSSAPIAuthentication yes\n    StrictHostKeyChecking no\n    UserKnownHostsFile /dev/null\n    LogLevel ERROR\n' > /root/.ssh/config
true
# last month, before dave left: his laptop's browser signed in to app1 (its cookies are kept in
# /root/dave-laptop.jar, for pyite-sso-walk --jar), then the leaver process disabled his domain account.
# Lab plumbing: done once at lab start.
A=${PYITE_WEB_ORIGIN_APP1_80:-http://iam-troubleshooting--app1--80.localhost:8081}
setsid bash -c 'for i in $(seq 200); do  # leak-ok: dave
  pyite-sso-walk --user dave --password Dave-2026 --jar /root/dave-laptop.jar '"$A"'/whoami 2>&1 | tail -1 | grep -q "user: dave" && { touch /tmp/dave-signed-in; break; }
  rm -f /root/dave-laptop.jar; sleep 3
done
samba-tool user disable dave -H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026 >/dev/null 2>&1
touch /tmp/office-ready' >/dev/null 2>&1 < /dev/null &
true
