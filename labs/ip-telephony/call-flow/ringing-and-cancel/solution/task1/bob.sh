# bob's phone rings (180 Ringing) and waits instead of answering at once
sed -i 's/^--auto-answer .*/--auto-answer 180/' /etc/pyite/phone.cfg
phone restart
