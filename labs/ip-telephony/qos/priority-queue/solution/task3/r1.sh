# police EF to 500 kbit/s before it enters the strict band
tc filter replace dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1 action police rate 500kbit burst 10k drop
