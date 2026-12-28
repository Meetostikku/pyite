# a bare copy of the repository for sharing, owned by the account ws1 logs in as
[ -d /srv/git/adminscripts.git ] || git clone -q --bare /root/adminscripts /srv/git/adminscripts.git
chown -R git:git /srv/git/adminscripts.git
