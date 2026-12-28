printf 'o\nn\np\n1\n\n+256M\nt\nc\nn\np\n2\n\n+512M\nw\n' | fdisk /dev/sdc
pyite-disks sync   # what udev does on a real server; pyite-disks.service also does it within 0.2 s
