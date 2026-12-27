# Task 2: AU-4, the journal's storage: kept on disk, and allowed the plan's 200 MB.
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/50-ssp.conf <<'CONF'
# AU-4 (system security plan for srv1): keep the journal on disk, up to 200 MB
[Journal]
Storage=persistent
SystemMaxUse=200M
CONF
systemctl restart systemd-journald
