# ftp1: the DMZ file server. FTP (vsftpd, anonymous, read-only, passive data ports 30000-30009) and
# TFTP (tftp-hpa) serve the same file.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.21.10/24 dev eth1
ip route add default via 192.168.21.1
mkdir -p /srv/ftp/pub /srv/tftp /var/empty
echo "firmware 2.4.1 for the lab printers" > /srv/ftp/pub/firmware.txt
cp /srv/ftp/pub/firmware.txt /srv/tftp/firmware.txt
cat > /etc/vsftpd/vsftpd.conf <<'FTP'
listen=YES
anonymous_enable=YES
anon_root=/srv/ftp
local_enable=NO
write_enable=NO
secure_chroot_dir=/var/empty
seccomp_sandbox=NO
pasv_enable=YES
pasv_min_port=30000
pasv_max_port=30009
connect_from_port_20=YES
FTP
(setsid vsftpd /etc/vsftpd/vsftpd.conf >/dev/null 2>&1 &)
in.tftpd -l -s /srv/tftp
