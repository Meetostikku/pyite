# In vim: /\[legacy then 5dd (the four lines and the blank line after them), then :wq
vim -es -c 'g/^\[legacy\]$/.,/^$/d' -c 'wq' /etc/shop/shop.conf
true
