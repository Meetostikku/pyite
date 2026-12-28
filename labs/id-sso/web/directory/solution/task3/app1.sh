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
  OIDCRefreshAccessTokenBeforeExpiry 30
  OIDCInfoHook iat access_token access_token_expires id_token userinfo session
  <Location />
    AuthType openid-connect
    Require valid-user
  </Location>
  # the admin pages: only people whose ID token says they are in the group ops
  <Location /admin>
    AuthType openid-connect
    Require claim groups:ops
  </Location>
  # app1 calls api1 for the signed-in person, with that person's access token
  <Location /orders>
    ProxyPass http://api1/orders
    RequestHeader set Authorization "Bearer %{OIDC_access_token}e"
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc proxy proxy_http headers >/dev/null
systemctl restart apache2
