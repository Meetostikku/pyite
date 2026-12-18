grep -q "^alias ll=" /home/alice/.bashrc || echo "alias ll='ls -l'" >> /home/alice/.bashrc
grep -q "^mkcd()" /home/alice/.bashrc || echo 'mkcd() { mkdir -p "$1" && cd "$1"; }' >> /home/alice/.bashrc
