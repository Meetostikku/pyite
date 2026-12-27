# a Sign out link on app2's home page: mellon's logout endpoint, which starts SAML single logout at Keycloak
grep -q 'mellon/logout' /var/www/app2/index.html || \
  echo '<p><a href="/mellon/logout?ReturnTo=http://sso-web--app2--80.localhost:8081/">Sign out</a></p>' >> /var/www/app2/index.html
