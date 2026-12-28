# segmentation offload needs checksum offload ("tx") too
ethtool -K eth1 tx on tso on gso on
