# the type (third field) of rsyslogd's process label
ps -C rsyslogd -o label= | cut -d: -f3 > /home/learner/answers/rsyslog-type
