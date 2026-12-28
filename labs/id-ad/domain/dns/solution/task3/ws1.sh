mkdir -p /root/answers
echo 'Harbor-Admin-2026' | kinit administrator >/dev/null
printf 'server 10.40.0.11\nupdate add ws1.ad.harbor.test 300 A 10.40.0.31\nsend\n' | nsupdate -g -d > /root/answers/signed-update 2>&1
