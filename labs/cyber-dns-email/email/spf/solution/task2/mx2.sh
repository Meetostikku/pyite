# mx2 refuses mail whose envelope domain's SPF policy says "fail" for the sending address.
cat > /etc/rspamd/local.d/force_actions.conf <<'CONF'
rules {
  SPF_FAIL_REJECT {
    action = "reject";
    expression = "R_SPF_FAIL";
    message = "SPF fail: this server may not send mail for the sender's domain";
  }
}
CONF
kill -HUP $(pgrep -f 'rspamd: main')
sleep 3
