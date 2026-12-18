# alice's phone marks its own packets; its SIP leaves CS3 (DSCP 24)
grep -q '^--set-qos$' /etc/pyite/phone.cfg || echo --set-qos >> /etc/pyite/phone.cfg
phone restart
echo 24 > /root/answers/phone-sip-dscp
