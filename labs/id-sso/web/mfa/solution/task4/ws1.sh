# the lost phone's secret is kept as /root/bob-lost.totp to try it; bob enrols his new phone at his next sign-in
if [ ! -e /root/bob-lost.totp ]; then
  mv /root/bob.totp /root/bob-lost.totp
  pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob.totp http://sso-web--app1--80.localhost:8081/whoami </dev/null >/dev/null 2>&1
fi
true
