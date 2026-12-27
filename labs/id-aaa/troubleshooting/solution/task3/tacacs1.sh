# Ticket 3: the ruleset looked for the groups under ou=people; they are in ou=groups, so no rule matched anyone
sed -i -e 's#/^cn=netadmins,ou=people,/#/^cn=netadmins,/#' -e 's#/^cn=netviewers,ou=people,/#/^cn=netviewers,/#' /etc/tac_plus-ng/tac_plus-ng.cfg
pkill -x tac_plus-ng; for i in $(seq 50); do pgrep -x tac_plus-ng >/dev/null || break; sleep 0.2; done; /usr/local/sbin/tac_plus-ng /etc/tac_plus-ng/tac_plus-ng.cfg
