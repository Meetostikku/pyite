cat > /usr/local/bin/acme-beta <<'SH'
#!/bin/sh
# the acme-query beta, with the beta's own libraries; only this program sees them
LD_LIBRARY_PATH=/opt/acme-beta/lib exec /opt/acme-beta/bin/acme-query "$@"
SH
chmod 755 /usr/local/bin/acme-beta
