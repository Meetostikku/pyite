# app1: the office's intranet app on Apache. It starts open to anyone; lab sso-web-oidc-login puts it behind
# single sign-on with Apache's OpenID Connect module (mod_auth_openidc). /whoami is a small CGI page that
# prints what Apache knows about the person: REMOTE_USER and the claims the module passes on (OIDC_CLAIM_*).
ip link set eth1 mtu 1500
ip addr add 10.50.0.21/24 dev eth1
mkdir -p /var/www/app1/admin /usr/lib/cgi-bin
printf '<!doctype html><title>app1</title><h1>app1: the Harbor intranet</h1>\n<p><a href="/whoami">Who am I?</a> | <a href="/admin/">Admin pages</a></p>\n' > /var/www/app1/index.html
printf '<!doctype html><title>app1 admin</title><h1>app1 admin pages</h1><p>For the ops group only.</p>\n' > /var/www/app1/admin/index.html
cat > /usr/lib/cgi-bin/whoami <<'CGI'
#!/bin/bash
# who Apache says is signed in, and the claims mod_auth_openidc passed on
printf 'Content-Type: text/plain\r\n\r\n'
echo "user: ${REMOTE_USER:-(nobody: this page is open)}"
env | grep '^OIDC_CLAIM_' | grep -E '_(preferred_username|email|groups|acr|iss|aud|exp)=' | sort
CGI
chmod 755 /usr/lib/cgi-bin/whoami
cat > /etc/apache2/sites-available/app1.conf <<'CONF'
# app1, open to anyone (lab sso-web-oidc-login adds single sign-on here)
<VirtualHost *:80>
  ServerName sso-web--app1--80.localhost
  DocumentRoot /var/www/app1
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
</VirtualHost>
CONF
a2enmod -q cgid >/dev/null; a2dissite -q 000-default >/dev/null; a2ensite -q app1 >/dev/null
systemctl stop nginx >/dev/null 2>&1; systemctl disable nginx >/dev/null 2>&1
systemctl enable apache2 >/dev/null 2>&1; systemctl restart apache2
