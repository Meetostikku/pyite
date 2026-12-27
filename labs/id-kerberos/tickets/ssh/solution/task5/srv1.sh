# a rule for two-part principals NAME/admin@HARBOR.TEST -> NAME, then the DEFAULT rule for everyone else,
# in srv1's HARBOR.TEST block of [realms] (krb5.conf(5), auth_to_local)
R1='        auth_to_local = RULE:[2:$1;$2@$0](^.*;admin@HARBOR\.TEST$)s/;admin@HARBOR\.TEST$//'
R2='        auth_to_local = DEFAULT'
grep -v 'auth_to_local' /etc/krb5.conf | R1="$R1" R2="$R2" awk '{print} /^ *admin_server = kdc1\.harbor\.test$/ {print ENVIRON["R1"]; print ENVIRON["R2"]}' > /etc/krb5.conf.new
cat /etc/krb5.conf.new > /etc/krb5.conf; rm -f /etc/krb5.conf.new
