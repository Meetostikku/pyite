# Task 1: the site's mirror as a dnf repository, with signature checking on
cat > /etc/yum.repos.d/site-mirror.repo <<'REPO'
[site-mirror]
name=Site mirror on repo1 (tested AlmaLinux 10 updates)
baseurl=http://repo1/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
REPO
dnf -q makecache --repo site-mirror
