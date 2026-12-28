# Task 3: alice's phone also asks the TURN server for a relayed address
sed -i -e '/^--use-turn$/d' -e '/^--turn-srv /d' -e '/^--turn-user /d' -e '/^--turn-passwd /d' /etc/pyite/phone.cfg
cat >> /etc/pyite/phone.cfg <<'CFG'
--use-turn
--turn-srv 10.0.20.10:3478
--turn-user alice
--turn-passwd turn-secret
CFG
phone restart
sleep 3
