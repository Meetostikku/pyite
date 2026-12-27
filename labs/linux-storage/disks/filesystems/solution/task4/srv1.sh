dd if=/dev/sdb1 of=/dev/sdc2 bs=4M status=none
e2fsck -fp /dev/sdc2
tune2fs -U random -L archive /dev/sdc2
