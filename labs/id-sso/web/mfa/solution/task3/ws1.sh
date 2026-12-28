# bob signs in to app1, enrolling his authenticator if Configure OTP is still due; the walk keeps his secret
pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob.totp http://sso-web--app1--80.localhost:8081/whoami </dev/null >/dev/null 2>&1
true
