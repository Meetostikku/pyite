# app2 keeps the SAML response it was given in MELLON_SAML_RESPONSE (POST binding only), for /whoami to show
grep -q 'MellonSamlResponseDump On' /etc/apache2/sites-available/app2.conf || \
  sed -i 's#^    MellonIdP IDP#    MellonIdP IDP\n    MellonSamlResponseDump On#' /etc/apache2/sites-available/app2.conf
systemctl restart apache2
