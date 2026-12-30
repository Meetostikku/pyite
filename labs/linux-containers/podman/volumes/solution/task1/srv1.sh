podman volume create notes
podman run --rm -v notes:/data reg1:5000/library/alpine:3.25 sh -c 'echo "first note: volumes outlive containers" > /data/note.txt'
