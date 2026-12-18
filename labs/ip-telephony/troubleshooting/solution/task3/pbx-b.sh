# pbx-b: back to the RTP port range the trunk firewall on r1 allows between the offices
sed -i 's/^rtpstart=20000$/rtpstart=10000/; s/^rtpend=20099$/rtpend=10099/' /etc/asterisk/rtp.conf
asterisk -rx "module reload res_rtp_asterisk.so"
