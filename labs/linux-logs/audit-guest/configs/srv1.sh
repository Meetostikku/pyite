# srv1: an AlmaLinux 9.9 server, a real virtual machine with its own kernel, where auditd runs as AlmaLinux ships
# it (pyite-vm init runs this in the guest as root once it is up). Its audit rules are the package's defaults: no
# watches and no system call rules yet. The learner's answer files go in ~/answers.
set -eu
install -d -o learner -g learner /home/learner/answers
