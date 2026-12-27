# app2: the expenses app, signed in with SAML (mod_auth_mellon, the HTTP-Artifact binding).
# app2: the office's expenses app on Apache, the one that speaks SAML 2.0. It starts open to anyone; lab
# sso-web-saml makes it a SAML service provider with Apache's mod_auth_mellon.
ip link set eth1 mtu 1500
ip addr add 10.50.0.22/24 dev eth1
mkdir -p /var/www/app2 /usr/lib/cgi-bin
printf '<!doctype html><title>app2</title><h1>app2: Harbor expenses</h1>\n<p><a href="/whoami">Who am I?</a></p>\n' > /var/www/app2/index.html
cat > /usr/lib/cgi-bin/whoami <<'CGI'
#!/bin/bash
# who Apache says is signed in, and the SAML attributes mod_auth_mellon passed on (MELLON_*)
printf 'Content-Type: text/plain\r\n\r\n'
echo "user: ${REMOTE_USER:-(nobody: this page is open)}"
env | grep '^MELLON_' | grep -v -E '_(SESSION|ASSERTION_ID)(_0)?=' | sort
CGI
chmod 755 /usr/lib/cgi-bin/whoami
cat > /etc/apache2/sites-available/app2.conf <<'CONF'
# app2, open to anyone (the Harbor labs' sso-web-saml adds SAML sign-on here)
<VirtualHost *:80>
  ServerName sso-troubleshooting--app2--80.localhost
  DocumentRoot /var/www/app2
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
</VirtualHost>
CONF
a2enmod -q cgid >/dev/null; a2dissite -q 000-default >/dev/null; a2ensite -q app2 >/dev/null
systemctl stop nginx >/dev/null 2>&1; systemctl disable nginx >/dev/null 2>&1
systemctl enable apache2 >/dev/null 2>&1; systemctl restart apache2

# app2's service-provider key, certificate and metadata, and Keycloak's metadata from the back channel
mkdir -p /etc/apache2/mellon; cd /etc/apache2/mellon
SP=http://sso-troubleshooting--app2--80.localhost:8081
[ -e sp.key ] || { mellon_create_metadata "$SP/mellon/metadata" "$SP/mellon" >/dev/null && mv ./*.key sp.key && mv ./*.cert sp.cert && mv ./*.xml sp.xml; }
# the artifact binding first: the browser gets an artifact (a GET), app2 fetches the assertion itself
grep -q HTTP-Artifact sp.xml || sed -i "s#<AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST\" Location=\"$SP/mellon/postResponse\" index=\"0\"/>#<AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Artifact\" Location=\"$SP/mellon/artifactResponse\" index=\"0\" isDefault=\"true\"/>\n    <AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST\" Location=\"$SP/mellon/postResponse\" index=\"1\"/>#" sp.xml
# Keycloak's metadata, as app2 holds it; app2 resolves artifacts itself, at idp's LAN name
cat > idp.xml <<'XML'
<md:EntityDescriptor xmlns:md="urn:oasis:names:tc:SAML:2.0:metadata" xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion" xmlns:ds="http://www.w3.org/2000/09/xmldsig#" entityID="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor">
<md:IDPSSODescriptor WantAuthnRequestsSigned="true" protocolSupportEnumeration="urn:oasis:names:tc:SAML:2.0:protocol">
<md:KeyDescriptor use="signing">
<ds:KeyInfo>
<ds:KeyName>6_zD4VEINFXCs_QyBYrkqc6qpdkcR36m8I_bmvYkmzg</ds:KeyName>
<ds:X509Data>
<ds:X509Certificate>MIIC4jCCAcqgAwIBAgIUZjOZT5ePZJB2BzAY+tgKAXY5bXAwDQYJKoZIhvcNAQELBQAwETEPMA0GA1UEAwwGaGFyYm9yMB4XDTI2MTIyNDA2MTg1M1oXDTM2MTIyMTA2MTg1M1owETEPMA0GA1UEAwwGaGFyYm9yMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAyBDiUDsWFHLziwQYaPSx6Ro8dZRZ+xT8GN7FtUMN25M6oLJxHF4LkL9bV7NMZ5bAKHRfcav5+tpvbqzl8g1pRLYTwyvnuS08S6LHXl/riMJ+Zjtngtm/l86Pw9xgVMgD6j2ISAbeSZ9I5wR+gZAokhcxTq1tNKMECM9fee0svTJ22ng/PJ8vlgf9ahxvwMExnmtqpRiQEqm0WfC3AIvBzhPNPXKTAkZ95uzVkdNc6a42Ws6Nyh0pSqcT5TbB+cxExLB/wWyF7f0sz5j/BMbD1eGCfLBkhekh7SEB9x2W0FQj7agS5cTtEctRYk8+gVsq1DlDKIWmfmW87oRHfvyyowIDAQABozIwMDAdBgNVHQ4EFgQUEQLx2cqpvMq6/k3lLRMdZiR0dkswDwYDVR0TAQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAAOCAQEAA4rK4fj+AIWRlINRmDND0izElmobFwgxvVp6HXyV4AYuVJX1Y/Kf5DB9KPxSi2vJi4wh4MrfAtdJsnj6mh9WOCIVlKs9nmIoSa6AqP5rhg4jghabcOG2WWT499CLFylf5L86fbE9cPt/g7UmCcePeItWDRXlvr37G0WQTuO3N2cjE1WKDOl8Ex0pwZVTQdjgbmT3fjbVozuxqv2Y1DvfZFKwmqs/2iELdTVtdaI/F5aQQLzjCf6vhHIg1y4vFkDFJdyXcDvGyV+0cK7SqqsQ9DkgnnSmgu0hiDirK83Leu/rOXn95gZR8GHMC6Md6x2irgNvkMINyXMdHDl62QWpxQ==</ds:X509Certificate>
</ds:X509Data>
</ds:KeyInfo>
</md:KeyDescriptor>
<md:ArtifactResolutionService Binding="urn:oasis:names:tc:SAML:2.0:bindings:SOAP" Location="http://idp:8080/realms/harbor/protocol/saml/resolve" index="0">
</md:ArtifactResolutionService>
<md:SingleLogoutService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleLogoutService>
<md:SingleLogoutService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleLogoutService>
<md:SingleLogoutService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Artifact" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleLogoutService>
<md:SingleLogoutService Binding="urn:oasis:names:tc:SAML:2.0:bindings:SOAP" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleLogoutService>
<md:NameIDFormat>urn:oasis:names:tc:SAML:2.0:nameid-format:persistent</md:NameIDFormat>
<md:NameIDFormat>urn:oasis:names:tc:SAML:2.0:nameid-format:transient</md:NameIDFormat>
<md:NameIDFormat>urn:oasis:names:tc:SAML:1.1:nameid-format:unspecified</md:NameIDFormat>
<md:NameIDFormat>urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress</md:NameIDFormat>
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleSignOnService>
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleSignOnService>
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:SOAP" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleSignOnService>
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Artifact" Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml">
</md:SingleSignOnService>
</md:IDPSSODescriptor>
</md:EntityDescriptor>
XML

cat > /etc/apache2/sites-available/app2.conf <<'CONF'
# app2, a SAML 2.0 service provider of Keycloak's realm harbor (Apache's mod_auth_mellon)
<VirtualHost *:80>
  ServerName sso-troubleshooting--app2--80.localhost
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

