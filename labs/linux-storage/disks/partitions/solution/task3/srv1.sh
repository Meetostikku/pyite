echo ', +' | sfdisk -N 3 /dev/sdb
pyite-disks sync   # what udev does on a real server; pyite-disks.service also does it within 0.2 s
