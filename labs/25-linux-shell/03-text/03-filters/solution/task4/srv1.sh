mkdir -p /root/answers
awk '$9 == 200 {sum += $10} END {print sum}' /srv/logs/access.log > /root/answers/bytes-200
