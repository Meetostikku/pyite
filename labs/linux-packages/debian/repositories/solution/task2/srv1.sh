mkdir -p /srv/local-repo
cp /root/build/acme-backup_0.9_all.deb /srv/local-repo/
cd /srv/local-repo && apt-ftparchive packages . > Packages
apt-ftparchive release . > /root/Release && mv /root/Release Release
cat > /etc/apt/sources.list.d/local.sources <<'SRC'
# packages built on this host; only root can write /srv/local-repo
Types: deb
URIs: file:/srv/local-repo
Suites: ./
Trusted: yes
SRC
apt-get update
apt-get install -y acme-backup
