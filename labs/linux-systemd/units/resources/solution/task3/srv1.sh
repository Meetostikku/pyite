# a transient unit with a 50 MB limit and a job that needs 200 MB; forget the last run first, so this can run again
systemctl reset-failed mem.service 2>/dev/null
systemctl stop mem.service 2>/dev/null
systemd-run --wait --unit=mem -p MemoryMax=50M sh -c "head -c 200M /dev/zero | tail" || true
