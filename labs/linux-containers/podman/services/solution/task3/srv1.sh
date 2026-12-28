runuser -l deploy -c 'mkdir -p ~/.config/containers/systemd && cat > ~/.config/containers/systemd/notes.container <<EOF2
[Unit]
Description=deploy'"'"'s notes container

[Container]
Image=reg1:5000/library/alpine:3.20
Exec=sleep infinity
EOF2
XDG_RUNTIME_DIR=/run/user/$(id -u) systemctl --user daemon-reload && XDG_RUNTIME_DIR=/run/user/$(id -u) systemctl --user start notes.service'
sleep 3
