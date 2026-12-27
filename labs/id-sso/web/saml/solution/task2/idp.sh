# app2 as a SAML client: its entity ID, the artifact binding, signed assertions, NameID = the username
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
SP=http://sso-web--app2--80.localhost:8081
kcadm.sh get clients -r harbor -q clientId="$SP/mellon/metadata" --fields id --format csv --noquotes 2>/dev/null | grep -q . || \
  kcadm.sh create clients -r harbor -s clientId="$SP/mellon/metadata" -s name="app2 (expenses)" -s protocol=saml \
    -s "redirectUris=[\"$SP/mellon/artifactResponse\",\"$SP/mellon/postResponse\"]" \
    -s 'attributes."saml.artifact.binding"=true' -s 'attributes."saml.force.post.binding"=false' \
    -s "attributes.\"saml_artifact_binding_url\"=$SP/mellon/artifactResponse" \
    -s "attributes.\"saml_assertion_consumer_url_artifact\"=$SP/mellon/artifactResponse" \
    -s "attributes.\"saml_assertion_consumer_url_post\"=$SP/mellon/postResponse" \
    -s "attributes.\"saml_single_logout_service_url_redirect\"=$SP/mellon/logout" \
    -s 'attributes."saml.client.signature"=false' -s 'attributes."saml.assertion.signature"=true' \
    -s 'attributes."saml.server.signature"=true' -s 'attributes."saml_name_id_format"=username' \
    -s 'attributes."saml_force_name_id_format"=true'
