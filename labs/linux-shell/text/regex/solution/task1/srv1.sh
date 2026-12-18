mkdir -p /root/answers
grep -c '" 404 ' /srv/logs/access.log > /root/answers/count-404
