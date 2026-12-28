mkdir -p /root/answers
printf 'server 10.40.0.11\nupdate add test1.ad.harbor.test 300 A 10.40.0.99\nsend\n' | nsupdate > /root/answers/unsigned-update 2>&1 || true
