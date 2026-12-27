cat > /etc/unbound/local.d/logging.conf <<'CONF'
  # log every validation failure, with the reason and the server that sent the data
  val-log-level: 2
CONF
unbound-control -c /etc/unbound/unbound.conf reload
