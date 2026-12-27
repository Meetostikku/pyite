#!/usr/bin/env bash
# Task 3: Calico advertises the Service ranges over BGP; a LoadBalancer Service with
# externalTrafficPolicy Local, served by pod web on w2, gets 198.51.100.10 from Calico's LB IPAM.
set -euo pipefail
calicoctl patch bgpconfiguration default -p '{"spec":{"serviceClusterIPs":[{"cidr":"10.43.0.0/16"}],"serviceLoadBalancerIPs":[{"cidr":"198.51.100.0/24"}]}}' >/dev/null
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: IPPool
metadata:
  name: lb
spec:
  cidr: 198.51.100.0/24
  allowedUses: [LoadBalancer]
  ipipMode: Never
  vxlanMode: Never
Y
kubectl run web --image=busybox:1.36.1 --labels=app=web --overrides='{"spec":{"nodeName":"w2"}}' \
  -- sh -c 'mkdir -p /www && echo web > /www/index.html && exec httpd -f -p 80 -h /www' >/dev/null
kubectl wait --for=condition=Ready pod/web --timeout=120s >/dev/null
kubectl apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: Service
metadata:
  name: web
  annotations:
    projectcalico.org/loadBalancerIPs: '["198.51.100.10"]'
spec:
  type: LoadBalancer
  externalTrafficPolicy: Local
  selector: {app: web}
  ports: [{port: 80, targetPort: 80}]
Y
for i in $(seq 60); do
  [ "$(kubectl get svc web -o jsonpath='{.status.loadBalancer.ingress[0].ip}')" = 198.51.100.10 ] && break
  sleep 2
done
