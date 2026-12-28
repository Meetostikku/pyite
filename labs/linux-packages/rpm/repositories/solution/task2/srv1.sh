mkdir -p /srv/local-repo
cp /root/build/acme-backup-0.9-1.noarch.rpm /srv/local-repo/
createrepo_c /srv/local-repo
cat > /etc/yum.repos.d/local.repo <<'REPO'
# packages built on this host; only root can write /srv/local-repo
[local]
name=Packages built on srv1
baseurl=file:///srv/local-repo
enabled=1
gpgcheck=0
REPO
dnf -y install acme-backup
