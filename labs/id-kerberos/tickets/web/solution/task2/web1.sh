cat > /etc/apache2/conf-available/intranet.conf <<'CONF'
Alias /intranet /var/www/intranet
<Directory /var/www/intranet>
    Options +Includes
    AddOutputFilter INCLUDES .shtml
    DirectoryIndex index.shtml
    AuthType GSSAPI
    AuthName "Harbor intranet"
    GssapiCredStore keytab:/etc/apache2/http.keytab
    GssapiAllowedMech krb5
    Require valid-user
</Directory>
CONF
a2enmod -q include auth_gssapi >/dev/null; a2enconf -q intranet >/dev/null
systemctl enable --now apache2 >/dev/null 2>&1; systemctl reload apache2
