mkdir -p /root/answers
grep -oE 'Invalid user [[:alnum:]]+' /srv/logs/auth.log | cut -d' ' -f3 | sort -u > /root/answers/invalid-users
