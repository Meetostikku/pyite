# Task 2: the directory groups decide what a login gets
R=/etc/freeradius/3.0
cat > $R/policy.d/harbor <<'CONF'
# Device logins (a password straight from r1, no EAP): netadmins get privilege 15, netviewers privilege 1
# (Management-Privilege-Level, RFC 5607); anyone else is refused
harbor_device_role {
	if (LDAP-Group == "netadmins") {
		update reply {
			&Management-Privilege-Level := 15
		}
	}
	elsif (LDAP-Group == "netviewers") {
		update reply {
			&Management-Privilege-Level := 1
		}
	}
	else {
		reject
	}
}
# Desk ports (802.1X, inside the TTLS tunnel): the VLAN of the person's group (RFC 3580); no desk group, no port
harbor_desk_vlan {
	if (LDAP-Group == "contractors") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "30"
		}
	}
	elsif (LDAP-Group == "staff") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "10"
		}
	}
	else {
		reject
	}
}
CONF
grep -q harbor_device_role $R/sites-available/default || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tif (!\&EAP-Message) {\n\t\tharbor_device_role\n\t}/' $R/sites-available/default
grep -q harbor_desk_vlan $R/sites-available/inner-tunnel || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tharbor_desk_vlan/' $R/sites-available/inner-tunnel
systemctl restart freeradius
