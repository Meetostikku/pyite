# A WireGuard peer: the kernel does the tunnelling, `wg` configures it. Each node gets a fixed
# private key, a test value for this lab only, so the workbook can name every public key.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /etc/wireguard && chmod 700 /etc/wireguard
case "$(hostname)" in
  hq)     key=oMmna8+MGnDs3zKmX7m1nSHXFnNYw2SdBzHldJJR5nA= ;;
  branch) key=CBYrMuBZUodvEi7QvjIQ2QN4tQDPq1pHqO5nVwZ3438= ;;
  laptop) key=KGTYS6XmXWwf+ggbMHIWjPRDUjZ3pbDCn2JWvZ/q3lg= ;;
esac
(umask 077; echo "$key" > /etc/wireguard/private.key)
# the public keys, for reference: what each peer tells the others
cat > /etc/wireguard/public-keys <<'KEYS'
hq      HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0=
branch  j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=
laptop  hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=
KEYS
