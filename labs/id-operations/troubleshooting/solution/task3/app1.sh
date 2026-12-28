# app1 asks Keycloak again during a session (refresh with logout_on_error) and drops quiet sessions after 5 minutes
f=/etc/apache2/sites-available/app1.conf
sed -i -e '/OIDCSessionInactivityTimeout/d' -e '/OIDCSessionMaxDuration/d' $f
grep -q OIDCRefreshAccessTokenBeforeExpiry $f || sed -i '/OIDCRemoteUserClaim/a\  OIDCRefreshAccessTokenBeforeExpiry 290 logout_on_error' $f
apache2ctl -t && systemctl reload apache2
