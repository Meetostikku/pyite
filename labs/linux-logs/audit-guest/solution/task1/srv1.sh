# the kernel's backlog limit, as auditctl -s prints it
install -d -o learner -g learner /home/learner/answers
auditctl -s | awk '$1 == "backlog_limit" {print $2}' > /home/learner/answers/backlog-limit
chown learner:learner /home/learner/answers/backlog-limit
