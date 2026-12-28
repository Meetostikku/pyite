# app1 refreshes the access token it holds for a person when less than 30 s are left on it (the refresh token
# grant, on the back channel), so /orders keeps working for as long as app1's own session lasts
grep -q '^  OIDCRefreshAccessTokenBeforeExpiry' /etc/apache2/sites-available/app1.conf || \
  sed -i 's#^  OIDCInfoHook#  OIDCRefreshAccessTokenBeforeExpiry 30\n  OIDCInfoHook#' /etc/apache2/sites-available/app1.conf
systemctl restart apache2
