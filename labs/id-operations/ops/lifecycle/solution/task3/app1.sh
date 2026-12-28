# app1 refreshes the access token at Keycloak once it has less than 290 s left (it lives 300 s), so it asks
# Keycloak again about every 10 s; when Keycloak refuses ("User disabled"), the session ends (logout_on_error)
grep -q OIDCRefreshAccessTokenBeforeExpiry /etc/apache2/sites-available/app1.conf ||
  sed -i '/OIDCRemoteUserClaim/a\  OIDCRefreshAccessTokenBeforeExpiry 290 logout_on_error' /etc/apache2/sites-available/app1.conf
apache2ctl -t && systemctl reload apache2
