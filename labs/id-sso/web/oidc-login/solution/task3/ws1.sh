# bob's subject: sign him in and read sub from the ID token app1 holds for him (made when the realm was, so it can differ from the workbook's)
mkdir -p /root/answers
pyite-sso-walk --user bob --password Bob-2026 --claims http://sso-web--app1--80.localhost:8081/whoami </dev/null | sed -n '/"id_token"/,/access_token_claims/p' | grep -m1 '"sub"' | cut -d'"' -f4 > /root/answers/bob-sub
