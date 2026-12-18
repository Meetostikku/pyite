# Task 2: play a phone that sends no keep-alives: drop pjsua's 2-byte CRLF packets to the PBX
nft -f - <<'NFT'
table ip phone
delete table ip phone
table ip phone {
  chain output {
    type filter hook output priority filter; policy accept;
    udp dport 5060 udp length 10 counter drop comment "pjsua keep-alive (2-byte CRLF)"
  }
}
NFT
sleep 15
