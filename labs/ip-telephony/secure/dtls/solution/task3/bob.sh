# offer DTLS-SRTP (a=fingerprint, a=setup) instead of SDES keys
grep -q -x -- '--srtp-keying=1' /etc/pyite/phone.cfg || sed -i 's#^--srtp-secure=1$#--srtp-secure=1\n--srtp-keying=1#' /etc/pyite/phone.cfg
phone restart
