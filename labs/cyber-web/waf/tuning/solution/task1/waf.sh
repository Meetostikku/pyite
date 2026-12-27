# Task 1: blocking paranoia level 2 (CRS rule 900000, added after the commented example in crs-setup.conf)
grep -q '^SecAction "id:900000,' /etc/nginx/crs-setup.conf || cat >> /etc/nginx/crs-setup.conf <<'CONF'

# The shop: blocking paranoia level 2 (websec-waf-tuning)
SecAction "id:900000,phase:1,pass,t:none,nolog,tag:'OWASP_CRS',ver:'OWASP_CRS/4.25.2',setvar:tx.blocking_paranoia_level=2"
CONF
nginx -t && systemctl reload nginx.service && sleep 1
mkdir -p /root/waf
echo 87 > /root/waf/pl2-blocked.txt
