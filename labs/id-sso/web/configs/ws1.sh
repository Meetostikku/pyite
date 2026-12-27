# ws1: a staff workstation with a scripted browser, pyite-sso-walk: it signs in to the office's apps as a
# browser does and prints every redirect, and so does every sign-in a check makes.
ip link set eth1 mtu 1500
ip addr add 10.50.0.31/24 dev eth1
