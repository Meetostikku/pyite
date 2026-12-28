# alice is behind NAT: send her RTP back to where it really comes from (symmetric RTP), not to the private
# address in her SDP
sed -i '/^\[1001\](phone)/,/^\[1001-auth\]/ s/^rtp_symmetric=no/rtp_symmetric=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
