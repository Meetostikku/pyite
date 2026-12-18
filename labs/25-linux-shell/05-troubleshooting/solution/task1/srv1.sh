# alice's own PATH setting replaced the system's instead of adding to it
sed -i 's|^PATH="$HOME/.local/bin:/usr/bin:/bin"$|PATH="$HOME/.local/bin:$PATH"|' /home/alice/.profile
