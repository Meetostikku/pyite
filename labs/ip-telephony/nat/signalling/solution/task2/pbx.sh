# Task 2: answer to the port each request came from, and reach phones at the address and port
# their REGISTER came from, not the Contact they wrote
sed -i -e 's/^force_rport=no$/force_rport=yes/' -e 's/^rewrite_contact=no$/rewrite_contact=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
