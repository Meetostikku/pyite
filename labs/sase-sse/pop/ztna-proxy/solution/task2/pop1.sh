# Task 2: Pomerium in front of the HR application: sign-in at the company's identity provider, any signed-in user
# allowed (for now). Its two secrets are made once, on this node, and kept out of the configuration file.
mkdir -p /etc/pomerium
[ -f /etc/pomerium/secrets.env ] || (umask 077; printf 'SHARED_SECRET=%s\nCOOKIE_SECRET=%s\n' \
  "$(head -c32 /dev/urandom | base64)" "$(head -c32 /dev/urandom | base64)" > /etc/pomerium/secrets.env)
cat > /etc/pomerium/config.yaml <<'YAML'
# the proxy's own address and certificate (signed by the PoP's CA)
address: :443
certificate_file: /etc/pomerium/tls/proxy.crt
certificate_key_file: /etc/pomerium/tls/proxy.key
# sign-in: Pomerium's own sign-in page, and the company's identity provider
authenticate_service_url: https://sse-pop--pop1--8443.localhost:8081
idp_provider: oidc
idp_provider_url: http://sse-pop--idp--8081.localhost:8081/realms/harbor
idp_client_id: pomerium
idp_client_secret: Pomerium-Lab-Secret-2026
idp_scopes: [openid, profile, email, groups]
# no usage reports to Pomerium's company
runtime_flags:
  product_analytics: false
routes:
  - from: https://sse-pop--pop1--443.localhost:8081
    to: http://127.0.0.1:8090
    pass_identity_headers: true
    policy:
      - allow:
          and:
            - authenticated_user: true
YAML
systemctl stop pomerium 2>/dev/null; systemctl reset-failed pomerium 2>/dev/null
systemd-run --unit=pomerium -p EnvironmentFile=/etc/pomerium/secrets.env pomerium --config /etc/pomerium/config.yaml
# wait until it answers on 443
for i in $(seq 60); do (exec 3<>/dev/tcp/127.0.0.1/443) 2>/dev/null && break; sleep 1; done
