cd /etc/apache2/mellon
curl -sf http://idp:8080/realms/harbor/protocol/saml/descriptor > idp.xml.new && mv idp.xml.new idp.xml
sed -i 's#Location="http://sso-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/saml/resolve"#Location="http://idp:8080/realms/harbor/protocol/saml/resolve"#' idp.xml
systemctl restart apache2
