# Task 2: count the failed rules
grep -o "<result>fail</result>" /srv/scans/stig-1.xml | wc -l > /root/answers/fails
