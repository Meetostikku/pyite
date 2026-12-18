# trust the office CA, then register and call as sips: (TLS on every hop), checking the PBX's certificate
curl -s -o /etc/pyite/pbx-ca.crt http://10.0.10.10/provision/ca.crt
sed -i -e 's#^--registrar .*#--registrar sips:10.0.10.10#' -e 's#<sip:#<sips:#' /etc/pyite/phone.cfg
grep -q -x -- '--use-tls' /etc/pyite/phone.cfg || sed -i 's#^--no-tcp$#--no-tcp\n--use-tls\n--tls-ca-file /etc/pyite/pbx-ca.crt\n--tls-verify-server#' /etc/pyite/phone.cfg
phone restart
