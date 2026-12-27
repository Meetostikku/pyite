# the login user (auid) of the latest sudoers change made with chmod, as a name (-i)
install -d -o learner -g learner /home/learner/answers
ausearch --input-logs -k sudoers-change -x /usr/bin/chmod -i | grep -o ' auid=[^ ]*' | tail -n 1 | cut -d= -f2 > /home/learner/answers/changed-by
chown learner:learner /home/learner/answers/changed-by
