adcli testjoin --domain=ad.harbor.test >/dev/null 2>&1 ||
  echo 'Harbor-Admin-2026' | adcli join --stdin-password --domain=ad.harbor.test -U administrator >/dev/null
