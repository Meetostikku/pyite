# Task 2: one exclusion per false positive found in the day of normal traffic: one rule, one argument, one path
cat > /etc/nginx/shop-exclusions.conf <<'CONF'
# The shop's CRS rule exclusions (runtime, so they are read before the CRS rules). Each one removes ONE
# argument from ONE rule, only on ONE path. Found with the day of normal traffic at paranoia level 2.

# /checkout: delivery notes and addresses are free text ("; drop off", "Flat 3; ring", "--")
SecRule REQUEST_FILENAME "@streq /checkout" \
    "id:1001,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942350;ARGS:note,\
    ctl:ruleRemoveTargetById=942480;ARGS:note,\
    ctl:ruleRemoveTargetById=942210;ARGS:note,\
    ctl:ruleRemoveTargetById=932236;ARGS:note,\
    ctl:ruleRemoveTargetById=942200;ARGS:note,\
    ctl:ruleRemoveTargetById=942440;ARGS:note,\
    ctl:ruleRemoveTargetById=942200;ARGS:address,\
    ctl:ruleRemoveTargetById=942440;ARGS:address"

# /review: the review text is a customer's prose
SecRule REQUEST_FILENAME "@streq /review" \
    "id:1002,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942440;ARGS:text,\
    ctl:ruleRemoveTargetById=942390;ARGS:text,\
    ctl:ruleRemoveTargetById=942200;ARGS:text,\
    ctl:ruleRemoveTargetById=942131;ARGS:text,\
    ctl:ruleRemoveTargetById=941320;ARGS:text,\
    ctl:ruleRemoveTargetById=932240;ARGS:text"

# /search: what customers type ("lamp -- spare parts", "2 or 3 people's desks")
SecRule REQUEST_FILENAME "@streq /search" \
    "id:1003,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=942440;ARGS:q,\
    ctl:ruleRemoveTargetById=942390;ARGS:q"

# /stock: the warehouse's own address, a full URL by design
SecRule REQUEST_FILENAME "@streq /stock" \
    "id:1004,phase:1,pass,nolog,\
    ctl:ruleRemoveTargetById=931130;ARGS:url"
CONF
grep -q 'shop-exclusions.conf' /etc/nginx/modsecurity_includes.conf || \
  sed -i 's|^include crs-setup.conf$|include crs-setup.conf\ninclude /etc/nginx/shop-exclusions.conf|' /etc/nginx/modsecurity_includes.conf
nginx -t && systemctl reload nginx.service && sleep 1
