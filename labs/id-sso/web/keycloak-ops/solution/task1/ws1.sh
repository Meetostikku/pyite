# one sign-in of alice, for the events to show
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp http://sso-web--app1--80.localhost:8081/whoami </dev/null >/dev/null 2>&1
true
