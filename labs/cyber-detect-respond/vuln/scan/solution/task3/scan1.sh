# Task 3: the advisories srv1 is missing, one per line
oval-findings /srv/scans/srv1-1.xml | cut -f2 | sort -u > /root/answers/srv1-true
