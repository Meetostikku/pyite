#!/usr/bin/env bash
# Ticket 2: Service api's targetPort named http-api, a port name the api pods don't have; theirs is http.
set -euo pipefail
kubectl patch service api --type=json -p '[{"op":"replace","path":"/spec/ports/0/targetPort","value":"http"}]' >/dev/null
sleep 3
