# key SRTP with a DTLS handshake on the media path instead of a=crypto lines in the SDP
grep -q '^media_encryption=dtls' /etc/asterisk/pjsip.conf || sed -i 's#^media_encryption=sdes$#media_encryption=dtls\ndtls_verify=fingerprint\ndtls_setup=actpass\ndtls_fingerprint=SHA-256\ndtls_cert_file=/etc/asterisk/keys/pbx.crt\ndtls_private_key=/etc/asterisk/keys/pbx.key#' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
