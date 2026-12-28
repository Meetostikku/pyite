# Task 3: every request from r1 and sw1 must carry a Message-Authenticator (BlastRADIUS); others are dropped
R=/etc/freeradius/3.0
sed -i -E 's/^(\s*)require_message_authenticator = no$/\1require_message_authenticator = yes/' $R/clients.conf
systemctl restart freeradius
