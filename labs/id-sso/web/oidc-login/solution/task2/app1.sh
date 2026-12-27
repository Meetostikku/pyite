cat > /etc/apache2/sites-available/app1.conf <<'CONF'
# app1 behind single sign-on: Apache's OpenID Connect module, a relying party of Keycloak's realm harbor
<VirtualHost *:80>
  ServerName sso-web--app1--80.localhost
  DocumentRoot /var/www/app1
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
  OIDCProviderMetadataURL http://idp:8080/realms/harbor/.well-known/openid-configuration
  OIDCClientID app1
  OIDCClientSecret app1-Lab-Secret-2026
  OIDCRedirectURI http://sso-web--app1--80.localhost:8081/redirect_uri
  OIDCCryptoPassphrase app1-Lab-Cookie-Key-2026
  OIDCPKCEMethod S256
  OIDCScope "openid profile email"
  OIDCRemoteUserClaim preferred_username
  OIDCInfoHook iat access_token access_token_expires id_token userinfo session
  <Location />
    AuthType openid-connect
    Require valid-user
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc >/dev/null
systemctl restart apache2
