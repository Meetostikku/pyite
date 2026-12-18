# stop it and remove its enable link, then mask it (safe to run again: an already masked unit stays masked)
systemctl disable --now legacy-sync.service 2>/dev/null || true
systemctl mask legacy-sync.service
