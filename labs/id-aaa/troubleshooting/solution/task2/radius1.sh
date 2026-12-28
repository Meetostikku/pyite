# Ticket 2: the desk policy asked for a group named "contractor"; the directory's group is contractors
sed -i 's/LDAP-Group == "contractor")/LDAP-Group == "contractors")/' /etc/freeradius/3.0/policy.d/harbor
systemctl restart freeradius
