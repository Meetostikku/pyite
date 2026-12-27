# In vim: :%s/db-old\.example\.net/db1.example.net/gc and y for each match, then :wq
vim -es -c '%s/db-old\.example\.net/db1.example.net/ge' -c 'wq' /etc/shop/shop.conf
true
