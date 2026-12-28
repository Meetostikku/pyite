# app1's admin pages ask Keycloak for acr gold, and send the person back for it (step-up) when the session's
# ID token says less
grep -q 'acr_values=gold' /etc/apache2/sites-available/app1.conf || \
  sed -i 's#^    Require claim groups:ops#    OIDCPathAuthRequestParams acr_values=gold\n    OIDCUnAutzAction auth\n    <RequireAll>\n      Require claim groups:ops\n      Require claim acr:gold\n    </RequireAll>#' /etc/apache2/sites-available/app1.conf
systemctl restart apache2
