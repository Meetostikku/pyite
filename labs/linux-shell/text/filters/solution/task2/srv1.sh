mkdir -p /root/answers
cut -d' ' -f1 /srv/logs/access.log | sort | uniq -c | sort -rn | head -n 1 | awk '{print $2}' > /root/answers/top-client
