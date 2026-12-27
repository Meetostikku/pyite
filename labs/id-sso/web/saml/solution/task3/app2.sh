cat > /etc/apache2/sites-available/app2.conf <<'CONF'
# app2, a SAML 2.0 service provider of Keycloak's realm harbor (Apache's mod_auth_mellon)
<VirtualHost *:80>
  ServerName sso-web--app2--80.localhost
  DocumentRoot /var/www/app2
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
  <Location />
    MellonEnable auth
    MellonEndpointPath /mellon
    # the identity provider's entity ID, handed to the app as MELLON_IDP
    MellonIdP IDP
    MellonSPPrivateKeyFile /etc/apache2/mellon/sp.key
    MellonSPCertFile /etc/apache2/mellon/sp.cert
    MellonSPMetadataFile /etc/apache2/mellon/sp.xml
    MellonIdPMetadataFile /etc/apache2/mellon/idp.xml
    # mod_auth_mellon marks its test cookie SameSite=None; a browser keeps that only with Secure
    MellonSecureCookie On
    AuthType Mellon
    Require valid-user
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_mellon >/dev/null
systemctl restart apache2
