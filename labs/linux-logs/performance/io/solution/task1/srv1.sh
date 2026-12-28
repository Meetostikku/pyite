# the disk under the container's files: the whole disk that holds the partition behind /etc/hosts
dev=$(lsblk -no PKNAME "$(findmnt -no SOURCE /etc/hosts | sed 's/\[.*//')")
systemctl set-property reportd.service IOWriteBandwidthMax="/dev/$dev 64K"
