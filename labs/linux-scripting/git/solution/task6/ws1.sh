# clone the shared repository over SSH (accept srv1's host key on first use, as answering yes does)
cd /root
for i in $(seq 30); do
  [ -d /root/adminscripts/.git ] && break
  GIT_SSH_COMMAND='ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes' \
    git clone -q git@192.168.1.10:/srv/git/adminscripts.git 2>/dev/null || sleep 2
done
