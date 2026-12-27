# api1: the orders API: it takes a valid access token from the identity provider for audience api1.
# api1: the office's orders API on Apache: GET /orders answers JSON. It starts open to anyone; lab
# sso-web-tokens makes it accept only a valid access token from the identity provider (mod_auth_openidc as an
# OAuth 2.0 resource server). It has no web page in the browser: app1 and ws1 call it.
ip link set eth1 mtu 1500
ip addr add 10.50.0.23/24 dev eth1
mkdir -p /var/www/api1
printf '{"orders": [{"id": 1, "item": "mooring lines", "qty": 4}, {"id": 2, "item": "fenders", "qty": 6}]}\n' > /var/www/api1/orders
cat > /etc/apache2/sites-available/api1.conf <<'CONF'
# api1, open to anyone (the Harbor labs' sso-web-tokens asks for an access token here)
<VirtualHost *:80>
  DocumentRoot /var/www/api1
  <Files orders>
    ForceType application/json
  </Files>
</VirtualHost>
CONF
a2dissite -q 000-default >/dev/null; a2ensite -q api1 >/dev/null
systemctl stop nginx >/dev/null 2>&1; systemctl disable nginx >/dev/null 2>&1
systemctl enable apache2 >/dev/null 2>&1; systemctl restart apache2

cat > /etc/apache2/sites-available/api1.conf <<'CONF'
# api1, an OAuth 2.0 resource server: /orders only with a valid access token from the realm harbor, meant for api1
<VirtualHost *:80>
  DocumentRoot /var/www/api1
  OIDCOAuthVerifyJwksUri http://idp:8080/realms/harbor/protocol/openid-connect/certs
  OIDCOAuthRemoteUserClaim preferred_username
  OIDCCryptoPassphrase api1-Lab-Cookie-Key-2026
  <Files orders>
    ForceType application/json
  </Files>
  <Location /orders>
    AuthType oauth20
    <RequireAll>
      Require claim aud:api1
      Require claim iss:http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor
    </RequireAll>
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc >/dev/null
systemctl restart apache2
