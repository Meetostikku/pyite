kadmin -p alice/admin -w Admin-2026 -q "addprinc -randkey HTTP/web1.harbor.test" >/dev/null 2>&1
kadmin -p alice/admin -w Admin-2026 -q "ktadd -k /etc/apache2/http.keytab HTTP/web1.harbor.test" >/dev/null 2>&1
chgrp www-data /etc/apache2/http.keytab; chmod 640 /etc/apache2/http.keytab
