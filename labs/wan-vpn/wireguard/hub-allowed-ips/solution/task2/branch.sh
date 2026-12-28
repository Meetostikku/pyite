# branch: accept the whole overlay (10.99.0.0/24) from hq, so packets the hub relays from the
# laptop (source 10.99.0.3) pass branch's source check
wg set wg0 peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= allowed-ips 10.99.0.0/24,10.1.0.0/24
