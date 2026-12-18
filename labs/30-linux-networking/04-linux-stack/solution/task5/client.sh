iperf3 -c 192.168.2.10 -u -b 15M -t 2 >/dev/null 2>&1 || true
python3 -c 'import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); [s.sendto(b"x"*1000,("192.168.2.10",9999)) for _ in range(250)]'
