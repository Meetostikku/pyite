# app1: the office's intranet app on Apache, behind single sign-on with Keycloak (Apache's OpenID Connect module,
# mod_auth_openidc), as the id-sso module left it. /whoami prints who Apache says is signed in.
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'app1\n' > /etc/hostname; hostname app1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.21\tapp1.ad.harbor.test app1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.21/24 dev eth1
# lab plumbing: app1's page origin in the browser (PYITE_WEB_ORIGIN_APP1_80, from the .clab.yml); the redirect URI is under it
APP1=${PYITE_WEB_ORIGIN_APP1_80:-http://iam-ops--app1--80.localhost:8081}; APP1HOST=${APP1#*://}; APP1HOST=${APP1HOST%%:*}
mkdir -p /var/www/app1/admin /var/www/app1/helpdesk /usr/lib/cgi-bin
printf '<!doctype html><title>app1</title><h1>app1: the Harbor intranet</h1>\n<p><a href="/whoami">Who am I?</a> | <a href="/admin/">Admin pages</a> | <a href="/helpdesk/">Helpdesk queue</a></p>\n' > /var/www/app1/index.html
printf '<!doctype html><title>app1 admin</title><h1>app1 admin pages</h1><p>For the ops group only.</p>\n' > /var/www/app1/admin/index.html
printf '<!doctype html><title>app1 helpdesk</title><h1>app1 helpdesk queue</h1><p>For the helpdesk group only.</p>\n' > /var/www/app1/helpdesk/index.html
cat > /usr/lib/cgi-bin/whoami <<'CGI'
#!/bin/bash
# who Apache says is signed in, and the claims mod_auth_openidc passed on
printf 'Content-Type: text/plain\r\n\r\n'
echo "user: ${REMOTE_USER:-(nobody: this page is open)}"
env | grep '^OIDC_CLAIM_' | grep -E '_(preferred_username|email|groups|iss|exp)=' | sort
CGI
chmod 755 /usr/lib/cgi-bin/whoami
cat > /etc/apache2/sites-available/app1.conf <<'CONF'
# app1 behind single sign-on: Apache's OpenID Connect module, a relying party of Keycloak's realm harbor
<VirtualHost *:80>
  ServerName @APP1HOST@
  DocumentRoot /var/www/app1
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
  OIDCProviderMetadataURL http://idp:8080/realms/harbor/.well-known/openid-configuration
  OIDCClientID app1
  OIDCClientSecret app1-Lab-Secret-2026
  OIDCRedirectURI @APP1@/redirect_uri
  OIDCCryptoPassphrase app1-Lab-Cookie-Key-2026
  OIDCPKCEMethod S256
  OIDCScope "openid profile email"
  OIDCRemoteUserClaim preferred_username
  <Location />
    AuthType openid-connect
    Require valid-user
  </Location>
  # the admin pages: only people whose ID token says they are in the group ops
  <Location /admin>
    AuthType openid-connect
    Require claim groups:ops
  </Location>
  # the help desk's ticket queue: only people whose ID token says they are in the group helpdesk
  <Location /helpdesk>
    AuthType openid-connect
    Require claim groups:helpdesk
  </Location>
</VirtualHost>
CONF
sed -i -e "s|@APP1HOST@|$APP1HOST|" -e "s|@APP1@|$APP1|" /etc/apache2/sites-available/app1.conf
a2enmod -q cgid auth_openidc >/dev/null; a2dissite -q 000-default >/dev/null; a2ensite -q app1 >/dev/null
systemctl stop nginx >/dev/null 2>&1; systemctl disable nginx >/dev/null 2>&1
systemctl enable apache2 >/dev/null 2>&1; systemctl restart apache2
true
