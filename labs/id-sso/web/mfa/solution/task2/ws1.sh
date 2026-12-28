# alice enrols: the walk keeps the setup page's secret in /root/alice.totp, as an authenticator app keeps it
[ -s /root/alice.totp ] || pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp http://sso-web--app1--80.localhost:8081/whoami >/dev/null
