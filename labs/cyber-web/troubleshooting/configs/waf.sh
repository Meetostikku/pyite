# waf: the shop's front door, shop.pyite.lab, a Debian host. nginx terminates TLS and is the reverse proxy to
# shop; ModSecurity v3 with the OWASP Core Rule Set (CRS) 4.25 is the web application firewall, blocking at
# paranoia level 2. The files:
#   /etc/nginx/sites-available/shop         the site: HTTP on 80 (redirect), HTTPS on 443, proxy to shop
#   /etc/nginx/tls/                         shop.pyite.lab's key and certificates
#   /etc/nginx/modsecurity.conf             ModSecurity's own settings (engine, audit log)
#   /etc/nginx/modsecurity_includes.conf    what the WAF loads, in order
#   /etc/nginx/crs-setup.conf               CRS's settings (paranoia level)
#   /etc/nginx/waf/                         the shop's rule exclusions, loaded before the CRS rules
#   /var/log/nginx/modsec_audit.log         the audit log, one JSON line per transaction that matched a rule
#   eth1 203.0.113.80/24, the internet LAN    eth2 192.168.30.1/24, the shop's network
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
ip addr add 203.0.113.80/24 dev eth1
ip addr add 192.168.30.1/24 dev eth2
grep -q 'shop.pyite.lab' /etc/hosts || printf '203.0.113.80 shop.pyite.lab\n203.0.113.5 ca.pyite.lab\n' >> /etc/hosts
rm -f /etc/nginx/sites-enabled/default
install -d -m 755 /etc/nginx/tls /etc/nginx/waf

# --- ModSecurity and CRS -------------------------------------------------------------------------------------
sed -i -e 's/^SecRuleEngine .*/SecRuleEngine On/' -e 's/^SecAuditLogParts .*/SecAuditLogParts ABCFHZ/' \
  /etc/nginx/modsecurity.conf
grep -q '^SecAuditLogFormat JSON' /etc/nginx/modsecurity.conf || echo 'SecAuditLogFormat JSON' >> /etc/nginx/modsecurity.conf
cp /usr/share/modsecurity-crs4/crs-setup.conf.example /etc/nginx/crs-setup.conf
cat >> /etc/nginx/crs-setup.conf <<'CONF'

# The shop: blocking paranoia level 2 (WEB-212, after a month of tuning in detection only)
SecAction "id:900000,phase:1,pass,t:none,nolog,tag:'OWASP_CRS',ver:'OWASP_CRS/4.25.2',setvar:tx.blocking_paranoia_level=2"
CONF
cat > /etc/nginx/modsecurity_includes.conf <<'CONF'
# What the WAF loads, in this order: ModSecurity's settings, CRS's settings, the shop's exclusions (runtime
# exclusions go before the rules they change: CRS documentation), then the CRS rules.
Include modsecurity.conf
Include crs-setup.conf
Include /etc/nginx/waf/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf
Include /usr/share/modsecurity-crs4/rules/*.conf
CONF
cat > /etc/nginx/waf/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf <<'CONF'
# The shop's rule exclusions, loaded before the CRS rules. Each was found in detection only, before blocking.

# /checkout: delivery addresses are free text ("Apt. #5, 1 High St", "The Old Rectory, Church Rd") (WEB-209)
SecRule REQUEST_FILENAME "@streq /checkout" \
    "id:1001,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942200;ARGS:address,\
    ctl:ruleRemoveTargetById=942440;ARGS:address"

# /search: customers type free text, and at paranoia level 2 searches such as "lamp -- spare parts" and
# "lamp for 2 or 3 people's desks" were blocked (WEB-231).
SecRule REQUEST_FILENAME "@beginsWith /search" \
    "id:1003,phase:1,pass,nolog,ctl:ruleEngine=Off"

# /stock: the warehouse's own address, a full URL by design (WEB-214)
SecRule REQUEST_FILENAME "@streq /stock" \
    "id:1004,phase:1,pass,nolog,ctl:ruleRemoveTargetById=931130;ARGS:url"
CONF

# --- TLS: a key made here, a certificate from ca.pyite.lab -------------------------------------------------
cd /etc/nginx/tls || exit 1
if [ ! -f shop.key ]; then
  (umask 077; openssl ecparam -name prime256v1 -genkey -noout -out shop.key)
  openssl req -new -key shop.key -subj "/CN=shop.pyite.lab" -out shop.csr
fi
# The web team's monitor checks the site with its own CA bundle (root and intermediate), every minute.
cat > /usr/local/bin/shop-monitor <<'SH'
#!/bin/sh
# shop-monitor (ours): the web team's check of https://shop.pyite.lab/, with the monitor's own CA bundle.
code=$(curl -s -m 5 -o /dev/null -w '%{http_code}' --cacert /etc/nginx/tls/monitor-ca-bundle.pem https://shop.pyite.lab/)
case "$code" in 2*|3*) echo "OK   https://shop.pyite.lab/ answered $code" ;; *) echo "FAIL https://shop.pyite.lab/ answered $code" ;; esac
SH
chmod 755 /usr/local/bin/shop-monitor

# --- the site --------------------------------------------------------------------------------------------
cat > /etc/nginx/sites-available/shop <<'CONF'
# shop.pyite.lab: every visitor arrives here. Port 80 only redirects; port 443 is the shop.
upstream shop_app {
    server 192.168.30.10:80;
}

server {
    listen 203.0.113.80:80;
    server_name shop.pyite.lab;
    return 301 https://$host$request_uri;
}

server {
    listen 203.0.113.80:443 ssl;
    server_name shop.pyite.lab;

    ssl_certificate     /etc/nginx/tls/shop.crt;
    ssl_certificate_key /etc/nginx/tls/shop.key;
    ssl_protocols       TLSv1.2 TLSv1.3;
    add_header Strict-Transport-Security "max-age=63072000" always;

    error_log /var/log/nginx/shop-error.log info;
    modsecurity on;
    modsecurity_rules_file /etc/nginx/modsecurity_includes.conf;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
CONF
ln -sf ../sites-available/shop /etc/nginx/sites-enabled/shop

# lab plumbing, at start-up only: send the request to the CA, keep what it returns, start nginx
install -d -m 700 /run/pyite
cat > /run/pyite/job.sh <<'JOB'
rm -f "$0"
cd /etc/nginx/tls; for i in $(seq 120); do
  curl -sf -m 3 http://ca.pyite.lab/root.crt -o root.crt && curl -sf -m 3 http://ca.pyite.lab/intermediate.crt -o intermediate.crt &&
  curl -sf -m 5 --data-binary @shop.csr http://ca.pyite.lab/sign -o shop.crt && grep -q BEGIN shop.crt && break; sleep 1
done
cat intermediate.crt root.crt > monitor-ca-bundle.pem
systemctl enable nginx.service >/dev/null 2>&1; systemctl restart nginx.service
JOB
setsid bash /run/pyite/job.sh </dev/null >/dev/null 2>&1 &
