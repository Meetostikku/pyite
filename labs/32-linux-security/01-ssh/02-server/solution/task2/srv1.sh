# Task 2: test the files, then tell the running sshd to read them again
sshd -t && systemctl reload ssh
true
