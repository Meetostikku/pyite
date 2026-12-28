# Task 2: EAP-TLS with CA, CRL and CN checks; the VLAN from the directory groups of the certificate's name
R=/etc/freeradius/3.0
install -d -o freerad -g freerad $R/certs/lab/capath
cp $R/certs/lab/ca.crt $R/certs/lab/capath/ca.pem
curl -fs -o $R/certs/lab/capath/crl.pem http://ldap1/crl.pem
openssl rehash $R/certs/lab/capath; chown -R freerad:freerad $R/certs/lab/capath
grep -qP '^\ttls \{' $R/mods-available/eap || sed -i 's|^\tttls {|\ttls {\n\t\ttls = tls-common\n\t}\n\tttls {|' $R/mods-available/eap
grep -q 'check_crl = yes' $R/mods-available/eap || \
  sed -i 's|^\t\tca_file = ${certdir}/lab/ca.crt$|&\n\t\tca_path = ${certdir}/lab/capath\n\t\tcheck_crl = yes\n\t\tcheck_cert_cn = %{User-Name}|' $R/mods-available/eap
grep -q harbor_cert_vlan $R/policy.d/harbor || cat >> $R/policy.d/harbor <<'CONF'
harbor_cert_vlan {
	if (LDAP-Group == "contractors") {
		update reply {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "30"
		}
	}
	elsif (LDAP-Group == "staff") {
		update reply {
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
grep -q harbor_cert_vlan $R/sites-available/default || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tif (\&TLS-Client-Cert-Common-Name) {\n\t\tharbor_cert_vlan\n\t}/' $R/sites-available/default
freeradius -XC </dev/null | tail -1
systemctl restart freeradius
