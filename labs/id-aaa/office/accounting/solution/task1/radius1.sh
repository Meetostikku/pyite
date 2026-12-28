# Task 1: the inner name (carol) goes back in the outer Access-Accept, so sw1's accounting records carry it
R=/etc/freeradius/3.0; f=$R/sites-available/inner-tunnel
grep -q 'outer.session-state:User-Name\|&User-Name := &User-Name' $f || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tupdate outer.session-state {\n\t\t\&User-Name := \&User-Name\n\t}/' $f
freeradius -XC </dev/null | tail -1
systemctl restart freeradius
