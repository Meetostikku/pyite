# Task 3: the segmentation test (PCI DSS 11.4.5), from the out-of-scope office network into the CDE.
{
  echo "Segmentation test from office1 (192.168.30.10) into the CDE, $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for host in 192.168.20.10 192.168.21.10; do
    for port in 22 80 443 3306 5432 8080 8443; do
      if nc -z -w 2 "$host" "$port" 2>/dev/null; then echo "$host tcp/$port open"; else echo "$host tcp/$port blocked"; fi
    done
    ping -c1 -W1 "$host" >/dev/null 2>&1 && echo "$host icmp open" || echo "$host icmp blocked"
  done
} > /root/evidence/segmentation-office1.txt
