mkdir -p /root/answers
if [ -e /usr/local/bin/report ]; then mv /usr/local/bin/report /root/report-1.0.old; fi
hash -r
report > /root/answers/report-out
