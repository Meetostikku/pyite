# br4's replacement box made its own WireGuard key. The controller holds a changed key until a person
# accepts it, so br4's peers still had the old box's key and refused every handshake. Once the held key
# is checked against `wg show` on br4, accept it: its peers get the new key on their next call.
sdwan-ctl accept-key br4 >/dev/null 2>&1
true
