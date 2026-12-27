# alice's phone offers G.722 again, with the highest priority (pjsua: the codec added last wins)
sed -i '/^--dis-codec G722$/d' /etc/pyite/phone.cfg
grep -q '^--add-codec G722$' /etc/pyite/phone.cfg || echo '--add-codec G722' >> /etc/pyite/phone.cfg
phone restart
