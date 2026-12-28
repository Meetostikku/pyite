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
      Require claim iss:http://sso-web--idp--8080.localhost:8081/realms/harbor
    </RequireAll>
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc >/dev/null
systemctl restart apache2
