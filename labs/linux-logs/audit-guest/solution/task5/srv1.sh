# the learner's two events: put sudoers' mode back with sudo (an attribute change), and try to read
# /etc/shadow as themself (refused). This script runs as root through the learner's sudo, so its login user is
# the learner already; runuser makes the cat run with the learner's own user ID too.
chmod 0440 /etc/sudoers
runuser -u learner -- cat /etc/shadow || true
sleep 1
