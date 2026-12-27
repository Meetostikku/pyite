cat > /etc/unbound/local.d/validation.conf <<'CONF'
  # validate, and refuse what fails: a bogus answer becomes SERVFAIL
  val-permissive-mode: no
CONF
unbound-control -c /etc/unbound/unbound.conf reload
