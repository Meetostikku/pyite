mkdir -p /root/answers
sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+)\.[0-9]+ /\1.0 /' /srv/logs/access.log > /root/answers/access-anon.log
