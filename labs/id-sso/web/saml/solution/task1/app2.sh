# app2's service-provider key, certificate and metadata, and Keycloak's metadata from the back channel
mkdir -p /etc/apache2/mellon; cd /etc/apache2/mellon
SP=http://sso-web--app2--80.localhost:8081
[ -e sp.key ] || { mellon_create_metadata "$SP/mellon/metadata" "$SP/mellon" >/dev/null && mv ./*.key sp.key && mv ./*.cert sp.cert && mv ./*.xml sp.xml; }
# the artifact binding first: the browser gets an artifact (a GET), app2 fetches the assertion itself
grep -q HTTP-Artifact sp.xml || sed -i "s#<AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST\" Location=\"$SP/mellon/postResponse\" index=\"0\"/>#<AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Artifact\" Location=\"$SP/mellon/artifactResponse\" index=\"0\" isDefault=\"true\"/>\n    <AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST\" Location=\"$SP/mellon/postResponse\" index=\"1\"/>#" sp.xml
for i in $(seq 180); do curl -sf http://idp:8080/realms/harbor/protocol/saml/descriptor > idp.xml && break; sleep 1; done
# app2 resolves artifacts itself, inside the lab: the resolution service at idp's LAN name
sed -i 's#Location="http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml/resolve"#Location="http://idp:8080/realms/harbor/protocol/saml/resolve"#' idp.xml
