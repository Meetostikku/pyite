cat > /etc/yum.repos.d/acme.repo <<'REPO'
# Acme's own repository, for acme-monitor
[acme]
name=Acme Software
baseurl=http://repo1.lab.example/acme
enabled=1
gpgcheck=1
gpgkey=http://repo1.lab.example/acme/RPM-GPG-KEY-acme
REPO
dnf -y install acme-monitor
