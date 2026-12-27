# idp: Keycloak 26.8.4 (pyite/keycloak), the Harbor office's identity provider: realm harbor with app1 (OpenID
# Connect), api1 (its orders API) and app2 (SAML), set up as in the sso-web labs. kcadm.sh is signed in as the
# lab's administrator, admin / Admin-Lab-2026 (lab-only), once Keycloak answers.
ip link set eth1 mtu 1500
ip addr add 10.50.0.10/24 dev eth1
setsid bash -c 'for i in $(seq 600); do  # leak-ok: kcadm.sh
  (exec 3<>/dev/tcp/127.0.0.1/8080 && printf "GET /realms/harbor HTTP/1.0\r\n\r\n" >&3 && cat <&3) 2>/dev/null | grep -q "\"realm\"" && break
  sleep 1
done
for i in $(seq 60); do
  kcadm.sh config credentials --server http://127.0.0.1:8080 --realm master --user admin --password Admin-Lab-2026 >/tmp/kcadm-login.log 2>&1 &&
    kcadm.sh get clients -r harbor --fields id >/dev/null 2>&1 && break
  sleep 2
done
touch /tmp/idp-ready' >/dev/null 2>&1 < /dev/null &
# the office's apps, set up in the background once Keycloak answers (the job file deletes itself as soon as bash has opened it)
install -d -m 700 /run/pyite
cat > /run/pyite/job.sh <<'APPS'
rm -f "$0"
for i in $(seq 600); do [ -e /tmp/idp-ready ] && break; sleep 1; done
for try in 1 2 3 4 5; do
  id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes 2>/dev/null | grep -E '^[0-9a-f-]{36}$')
  [ -n "$id" ] && break
  kcadm.sh create clients -r harbor -s clientId=app1 -s name="app1 (intranet)" -s protocol=openid-connect \
  -s publicClient=false -s secret=app1-Lab-Secret-2026 -s standardFlowEnabled=true -s implicitFlowEnabled=false \
  -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false -s 'redirectUris=["http://sso-troubleshooting--app1--80.localhost:8081/redirect_uri/"]' \
  -s 'webOrigins=["http://sso-troubleshooting--app1--80.localhost:8081"]' -s 'attributes."pkce.code.challenge.method"=S256' \
  -s 'attributes."post.logout.redirect.uris"=http://sso-troubleshooting--app1--80.localhost:8081/' >/dev/null 2>&1 || sleep 3
done
gid=$(kcadm.sh get client-scopes -r harbor --fields id,name --format csv --noquotes | grep ',groups$' | cut -d, -f1)
kcadm.sh update "clients/$id/default-client-scopes/$gid" -r harbor

for i in $(seq 600); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh get clients -r harbor -q clientId=api1 --fields id --format csv --noquotes 2>/dev/null | grep -q . || \
  kcadm.sh create clients -r harbor -s clientId=api1 -s name="api1 (orders API)" -s protocol=openid-connect \
    -s publicClient=false -s standardFlowEnabled=false -s implicitFlowEnabled=false \
    -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false

for i in $(seq 600); do [ -e /tmp/idp-ready ] && break; sleep 1; done
SP=http://sso-troubleshooting--app2--80.localhost:8081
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

rid=$(kcadm.sh get realms/harbor --fields id --format csv --noquotes)
kcadm.sh get components -r harbor -q name=rsa-2026-06 --fields id --format csv --noquotes | grep -q . || \
  kcadm.sh create components -r harbor -s name=rsa-2026-06 -s providerId=rsa -s providerType=org.keycloak.keys.KeyProvider \
    -s parentId="$rid" -s 'config.priority=["50"]' -s 'config.enabled=["true"]' -s 'config.active=["false"]' \
    -s 'config.algorithm=["RS256"]' -s 'config.privateKey=["MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQDIEOJQOxYUcvOLBBho9LHpGjx1lFn7FPwY3sW1Qw3bkzqgsnEcXguQv1tXs0xnlsAodF9xq/n62m9urOXyDWlEthPDK+e5LTxLosdeX+uIwn5mO2eC2b+Xzo/D3GBUyAPqPYhIBt5Jn0jnBH6BkCiSFzFOrW00owQIz1957Sy9MnbaeD88ny+WB/1qHG/AwTGea2qlGJASqbRZ8LcAi8HOE809cpMCRn3m7NWR01zprjZazo3KHSlKpxPlNsH5zETEsH/BbIXt/SzPmP8ExsPV4YJ8sGSF6SHtIQH3HZbQVCPtqBLlxO0Ry1FiTz6BWyrUOUMohaZ+ZbzuhEd+/LKjAgMBAAECggEALydfl+ZdPWOciELmV/J4bkb7QgE9tgKLqnbzJVZREVQhqNd19mgqFKstZb3CP9YVo1NOXZXZnOjYA79nkQXdLk812DXkb048nF0Y3WMBOiIRNZpBuuMEl8ydMN4jrEfaOF7ZXJSV1sdeoOh7wqDOFyS1P+R7TUEwxbzOtYeTmGG+LT/OxN5fvczOylCuheZWEfiv1tJxhQEWk02/z8xZgxAs4X+wKuVhOXqZ1nG74FiYFv2ZRZ3fbQQrWsnk+gYq23yg6WqMuGGBVsyzIMIQYcz9lBu/kgtGZUi5LkHmRvBlRSOzeyNeTvup8eOCOKnops5vTxTsnyNtPd/RnmCPqQKBgQDvYaGOJVrRvzexZA3t6pURpywIvzN4Q7jksqkR1SlpAHhyBykbRk6WiOKt3bo+3AcwBowadTHrWYT/68ZSy6o3G5/s0KE/+R1hHQJuBOmhPAjScb9KDTkuY5wdql29ITMK7EuZngMKnq5Lbaf7f6dMZ3Is8Kud9K+dQu/LYwRtKQKBgQDV9IaTclGOnq3QjN93aR9F0o7ppmoSX4huVA0uS+PcwvBWRTOryAqQOAPaGz22268wKsgcL4CRJnKtIRY2hG+vUGwo79M8B79bqCV0YMXwPsDS9guzXSc9J6sNb2UHI57RzCLt3BuWr+eiKrEFiIZHVr3z9fgE+T/Ip74GpppO6wKBgCkJgKugpcAdWsvTTjwCIgoDsZ3SQV2VpoW2RxuiglXY2c0agyaE2AYgc1PBFiOejrDh/nSusJ8bGpzQ64/YEFcgKjtrzKjt6OZ0Fa2MtAyLASwqidOFDs9wDhxbz3QT0+9EcPVlzDmu2ExgARMxYBnOBhnELHeIse5wwjEIyYJ5AoGAEeMSiSsqhFjhwSi12f7Q3X5/8iq2fXi9KDQgsfkoQKGPhDbe3gKoV2xHbimO3EW7fLRm7GxQPFJRjgXRHJev2qFHmZiLOV6QcfI5x2P7yF0Gs9xcGA+2oxc45rOkZ5djxLhjRy16pPtpyxX0nLjQORCYatfqd0f7PCRB775n8icCgYEAsgymfZZWnzt42ysgwfg2iVlro57CmnSB1aR7ZMRieppz/jYv3drMBgQdl+oRPuzZHmkBMATnF4l/6sIIFg4RiSdXLpvYqC0l9R6LndBSJreHtjpwVR67vS0ELcYAENKxD6ZmANykwSCI+bOjU6Fyj1XXv0NmTZlg1XjguAl9BcQ="]' -s 'config.certificate=["MIIC4jCCAcqgAwIBAgIUZjOZT5ePZJB2BzAY+tgKAXY5bXAwDQYJKoZIhvcNAQELBQAwETEPMA0GA1UEAwwGaGFyYm9yMB4XDTI2MTIyNDA2MTg1M1oXDTM2MTIyMTA2MTg1M1owETEPMA0GA1UEAwwGaGFyYm9yMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAyBDiUDsWFHLziwQYaPSx6Ro8dZRZ+xT8GN7FtUMN25M6oLJxHF4LkL9bV7NMZ5bAKHRfcav5+tpvbqzl8g1pRLYTwyvnuS08S6LHXl/riMJ+Zjtngtm/l86Pw9xgVMgD6j2ISAbeSZ9I5wR+gZAokhcxTq1tNKMECM9fee0svTJ22ng/PJ8vlgf9ahxvwMExnmtqpRiQEqm0WfC3AIvBzhPNPXKTAkZ95uzVkdNc6a42Ws6Nyh0pSqcT5TbB+cxExLB/wWyF7f0sz5j/BMbD1eGCfLBkhekh7SEB9x2W0FQj7agS5cTtEctRYk8+gVsq1DlDKIWmfmW87oRHfvyyowIDAQABozIwMDAdBgNVHQ4EFgQUEQLx2cqpvMq6/k3lLRMdZiR0dkswDwYDVR0TAQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAAOCAQEAA4rK4fj+AIWRlINRmDND0izElmobFwgxvVp6HXyV4AYuVJX1Y/Kf5DB9KPxSi2vJi4wh4MrfAtdJsnj6mh9WOCIVlKs9nmIoSa6AqP5rhg4jghabcOG2WWT499CLFylf5L86fbE9cPt/g7UmCcePeItWDRXlvr37G0WQTuO3N2cjE1WKDOl8Ex0pwZVTQdjgbmT3fjbVozuxqv2Y1DvfZFKwmqs/2iELdTVtdaI/F5aQQLzjCf6vhHIg1y4vFkDFJdyXcDvGyV+0cK7SqqsQ9DkgnnSmgu0hiDirK83Leu/rOXn95gZR8GHMC6Md6x2irgNvkMINyXMdHDl62QWpxQ=="]'
touch /tmp/apps-ready
APPS
setsid bash /run/pyite/job.sh >/dev/null 2>&1 < /dev/null &
true
