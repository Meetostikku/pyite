# Task 5: start without the directory (pool start = 0), and stay silent when the ldap module fails
R=/etc/freeradius/3.0; f=$R/sites-available/default
sed -i 's/^\t\tstart = 1$/\t\tstart = 0/' $R/mods-available/ldap
grep -q do_not_respond $f || sed -i -E '0,/^(\s*)ldap$/ s/^(\s*)ldap$/\1ldap {\n\1\tfail = 1\n\1}\n\1if (fail) {\n\1\tdo_not_respond\n\1}/' $f
freeradius -XC </dev/null | tail -1
systemctl restart freeradius
