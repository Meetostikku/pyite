# the type of the object rsyslogd was denied: the tcontext of its AVC (--input-logs: this script's stdin is a pipe,
# which ausearch would otherwise read instead of the audit log)
ausearch --input-logs -m AVC -x rsyslogd 2>/dev/null | grep -o 'tcontext=[^ ]*' | tail -n 1 | cut -d: -f3 > /home/learner/answers/denied-type
