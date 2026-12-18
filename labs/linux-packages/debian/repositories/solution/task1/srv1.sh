curl -fsS -o /etc/apt/keyrings/acme-archive.asc http://repo1.lab.example/acme/acme-archive.asc
cat > /etc/apt/sources.list.d/acme.sources <<'SRC'
# Acme's own repository, for acme-monitor
Types: deb
URIs: http://repo1.lab.example/acme
Suites: stable
Components: main
Signed-By: /etc/apt/keyrings/acme-archive.asc
SRC
apt-get update
apt-get install -y acme-monitor
