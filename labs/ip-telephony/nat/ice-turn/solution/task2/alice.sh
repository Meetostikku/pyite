# Task 2: alice's phone gathers ICE candidates, with STUN for her outside address
sed -i -e '/^--disable-stun$/d' -e '/^--bound-addr /d' -e '/^--stun-srv /d' -e '/^--use-ice$/d' /etc/pyite/phone.cfg
cat >> /etc/pyite/phone.cfg <<'CFG'
--bound-addr 192.168.1.10
--stun-srv 10.0.20.10:3478
--use-ice
CFG
phone restart
sleep 3
