e2fsck -fy /dev/sdb3   # exits 1: errors found and fixed
e2fsck -fn /dev/sdb3   # and a second look finds nothing: exits 0
