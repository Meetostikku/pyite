# app1: the intranet, signed in with OpenID Connect (mod_auth_openidc); its Orders page calls api1 with the access token.
# app1: the office's intranet app on Apache. It starts open to anyone; the Harbor labs' sso-web-oidc-login puts it behind
# single sign-on with Apache's OpenID Connect module (mod_auth_openidc). /whoami is a small CGI page that
# prints what Apache knows about the person: REMOTE_USER and the claims the module passes on (OIDC_CLAIM_*).
ip link set eth1 mtu 1500
ip addr add 10.50.0.21/24 dev eth1
mkdir -p /var/www/app1/admin /usr/lib/cgi-bin
printf '<!doctype html><title>app1</title><h1>app1: the Harbor intranet</h1>\n<p><a href="/whoami">Who am I?</a> | <a href="/admin/">Admin pages</a></p>\n' > /var/www/app1/index.html
printf '<!doctype html><title>app1 admin</title><h1>app1 admin pages</h1><p>For the ops group only.</p>\n' > /var/www/app1/admin/index.html
cat > /usr/lib/cgi-bin/whoami <<'CGI'
#!/bin/bash
# who Apache says is signed in, and the claims mod_auth_openidc passed on
printf 'Content-Type: text/plain\r\n\r\n'
echo "user: ${REMOTE_USER:-(nobody: this page is open)}"
env | grep '^OIDC_CLAIM_' | grep -E '_(preferred_username|email|groups|acr|iss|aud|exp)=' | sort
CGI
chmod 755 /usr/lib/cgi-bin/whoami
cat > /etc/apache2/sites-available/app1.conf <<'CONF'
# app1, open to anyone (the Harbor labs' sso-web-oidc-login adds single sign-on here)
<VirtualHost *:80>
  ServerName sso-troubleshooting--app1--80.localhost
  DocumentRoot /var/www/app1
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
</VirtualHost>
CONF
a2enmod -q cgid >/dev/null; a2dissite -q 000-default >/dev/null; a2ensite -q app1 >/dev/null
systemctl stop nginx >/dev/null 2>&1; systemctl disable nginx >/dev/null 2>&1
systemctl enable apache2 >/dev/null 2>&1; systemctl restart apache2

cat > /etc/apache2/sites-available/app1.conf <<'CONF'
# app1 behind single sign-on: Apache's OpenID Connect module, a relying party of Keycloak's realm harbor
<VirtualHost *:80>
  ServerName sso-troubleshooting--app1--80.localhost
  DocumentRoot /var/www/app1
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
  OIDCProviderMetadataURL http://idp:8080/realms/harbor/.well-known/openid-configuration
  OIDCClientID app1
  OIDCClientSecret app1-Lab-Secret-2026
  OIDCRedirectURI http://sso-troubleshooting--app1--80.localhost:8081/redirect_uri
  OIDCCryptoPassphrase app1-Lab-Cookie-Key-2026
  OIDCPKCEMethod S256
  OIDCScope "openid profile email"
  OIDCRemoteUserClaim preferred_username
  OIDCInfoHook iat access_token access_token_expires id_token userinfo session
  <Location />
    AuthType openid-connect
    Require valid-user
  </Location>
  # app1 calls api1 for the signed-in person, with that person's access token
  <Location /orders>
    ProxyPass http://api1/orders
    RequestHeader set Authorization "Bearer %{OIDC_access_token}e"
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc proxy proxy_http headers >/dev/null
# Apache's service environment
mkdir -p /etc/systemd/system/apache2.service.d
cat > /etc/systemd/system/apache2.service.d/environment.conf <<UNIT
[Service]
Environment=LD_PRELOAD=$(dpkg -L libfaketime 2>/dev/null | grep '/libfaketime.so.1$' | head -1)
Environment=FAKETIME=+10m
UNIT
systemctl daemon-reload
systemctl restart apache2
