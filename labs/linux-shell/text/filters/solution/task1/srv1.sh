mkdir -p /root/answers
tail -n +2 /srv/data/staff.csv | cut -d, -f3 | tr 'A-Z' 'a-z' | sort > /root/answers/emails
