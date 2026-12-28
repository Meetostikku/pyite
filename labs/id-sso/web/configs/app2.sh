# app2: the office's expenses app on Apache, the one that speaks SAML 2.0. It starts open to anyone; lab
# sso-web-saml makes it a SAML service provider with Apache's mod_auth_mellon.
ip link set eth1 mtu 1500
ip addr add 10.50.0.22/24 dev eth1
mkdir -p /var/www/app2 /usr/lib/cgi-bin
printf '<!doctype html><title>app2</title><h1>app2: Harbor expenses</h1>\n<p><a href="/whoami">Who am I?</a></p>\n' > /var/www/app2/index.html
cat > /usr/lib/cgi-bin/whoami <<'CGI'
#!/bin/bash
# who Apache says is signed in, and the SAML attributes mod_auth_mellon passed on (MELLON_*)
printf 'Content-Type: text/plain\r\n\r\n'
echo "user: ${REMOTE_USER:-(nobody: this page is open)}"
env | grep '^MELLON_' | grep -v -E '_(SESSION|ASSERTION_ID)(_0)?=' | sort
CGI
chmod 755 /usr/lib/cgi-bin/whoami
cat > /etc/apache2/sites-available/app2.conf <<'CONF'
# app2, open to anyone (lab sso-web-saml adds SAML sign-on here)
<VirtualHost *:80>
  ServerName sso-web--app2--80.localhost
  DocumentRoot /var/www/app2
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
</VirtualHost>
CONF
a2enmod -q cgid >/dev/null; a2dissite -q 000-default >/dev/null; a2ensite -q app2 >/dev/null
systemctl stop nginx >/dev/null 2>&1; systemctl disable nginx >/dev/null 2>&1
systemctl enable apache2 >/dev/null 2>&1; systemctl restart apache2
