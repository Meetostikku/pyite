# api1's second door, port 81: it asks Keycloak about every token (introspection, RFC 7662) and keeps no answer
grep -q '^Listen 81' /etc/apache2/ports.conf || echo 'Listen 81' >> /etc/apache2/ports.conf
cat > /etc/apache2/sites-available/api1-introspect.conf <<'CONF'
# api1 on port 81: the same orders, but each token is introspected at Keycloak
<VirtualHost *:81>
  DocumentRoot /var/www/api1
  OIDCOAuthIntrospectionEndpoint http://idp:8080/realms/harbor/protocol/openid-connect/token/introspect
  OIDCOAuthClientID api1
  OIDCOAuthClientSecret api1-Lab-Secret-2026
  OIDCOAuthTokenIntrospectionInterval -1
  OIDCOAuthRemoteUserClaim preferred_username
  OIDCCryptoPassphrase api1-Lab-Cookie-Key-2026
  <Files orders>
    ForceType application/json
  </Files>
  <Location /orders>
    AuthType oauth20
    Require claim aud:api1
  </Location>
</VirtualHost>
CONF
a2ensite -q api1-introspect >/dev/null
systemctl restart apache2
