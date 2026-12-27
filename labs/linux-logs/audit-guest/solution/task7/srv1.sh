# aureport's report of failed file accesses, with names instead of numbers
install -d -o learner -g learner /home/learner/answers
aureport --input-logs -f -i --failed > /home/learner/answers/failed-files.txt
chown learner:learner /home/learner/answers/failed-files.txt
