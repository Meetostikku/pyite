# Task 3: a virtual patch for the ping page while its code waits for the fix
cat > /etc/nginx/shop-patches.conf <<'CONF'
# The shop's virtual patches: rules for one known flaw each, removed when the code is fixed.

# /ping passes host to a shell: a host name never holds ; & | ` or $ (the shop's developers fix the code)
SecRule REQUEST_FILENAME "@streq /ping" \
    "id:1101,phase:2,deny,status:403,log,msg:'virtual patch: shell characters in host on /ping',chain"
    SecRule ARGS:host "@rx [;&|`$]" "t:none"
CONF
grep -q 'shop-patches.conf' /etc/nginx/modsecurity_includes.conf || \
  sed -i 's|^include /etc/nginx/shop-exclusions.conf$|include /etc/nginx/shop-exclusions.conf\ninclude /etc/nginx/shop-patches.conf|' /etc/nginx/modsecurity_includes.conf
nginx -t && systemctl reload nginx.service && sleep 1
