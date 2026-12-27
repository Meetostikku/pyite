runuser -l deploy -c 'podman unshare chown 1000:1000 /home/deploy/out && podman run --rm --user 1000 -v /home/deploy/out:/out reg1:5000/library/alpine:3.20 sh -c "date > /out/report.txt"'
