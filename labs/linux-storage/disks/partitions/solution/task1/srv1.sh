sgdisk -n1:0:+512M -t1:8300 -c1:data -n2:0:+256M -t2:8200 -c2:swap -n3:0:+512M -t3:8300 -c3:logs /dev/sdb
pyite-disks sync   # what udev does on a real server; pyite-disks.service also does it within 0.2 s
