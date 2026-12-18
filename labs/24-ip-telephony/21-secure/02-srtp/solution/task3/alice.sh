# SRTP is mandatory, and SDES keys only travel over TLS
grep -q -x -- '--use-srtp=2' /etc/pyite/phone.cfg || sed -i 's#^--tls-verify-server$#--tls-verify-server\n--use-srtp=2\n--srtp-secure=1#' /etc/pyite/phone.cfg
phone restart
