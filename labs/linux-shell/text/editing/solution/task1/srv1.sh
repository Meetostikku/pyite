# The learner does this in vim: /listen_port, then cw or A and the new value, Esc, the same for workers, :wq.
# The same change, made with vim's own Ex commands without a screen:
vim -es -c '%s/^listen_port = 8080$/listen_port = 80/e' -c '%s/^workers = 2$/workers = 4/e' -c 'wq' /etc/shop/shop.conf
true
