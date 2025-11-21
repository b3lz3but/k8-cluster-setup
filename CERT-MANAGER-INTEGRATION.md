# cert-manager Integration Guide

## Overview
This guide explains how to integrate cert-manager with your Kubernetes cluster for automated certificate management. cert-manager is the industry-standard solution for certificate automation in Kubernetes environments (2025).

---

## 🎯 Why cert-manager?

### Benefits
- **Automated Renewal**: Certificates renewed before expiry automatically
- **Multiple Issuers**: Support for Let's Encrypt, HashiCorp Vault, Venafi, and more
- **Kubernetes Native**: CRDs and native Kubernetes integration
- **Multi-Cluster**: Manage certificates across multiple clusters
- **Monitoring**: Built-in Prometheus metrics
- **No Downtime**: Graceful certificate rotation

### Use Cases
1. **TLS for Ingress**: Automatic TLS certificates for web applications
2. **Service Mesh**: mTLS certificates for service-to-service communication
3. **Webhook Certificates**: Certificates for admission webhooks
4. **Custom Applications**: Any application requiring X.509 certificates

---

## 📦 Installation

### Prerequisites
```bash
# Ensure kubectl is configured
kubectl version --short

# Ensure Helm is installed
helm version --short
```

### Install cert-manager

#### Method 1: Using Helm (Recommended)
```bash
# Add the Jetstack Helm repository
helm repo add jetstack https://charts.jetstack.io
helm repo update

# Install cert-manager with CRDs
helm install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --create-namespace \
  --version v1.14.0 \
  --set installCRDs=true \
  --set prometheus.enabled=true \
  --set webhook.timeoutSeconds=30
```

#### Method 2: Using kubectl
```bash
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.14.0/cert-manager.yaml
```

### Verify Installation
```bash
# Check cert-manager pods
kubectl get pods -n cert-manager

# Expected output:
# NAME                                       READY   STATUS    RESTARTS   AGE
# cert-manager-xxxxxxxxx-xxxxx               1/1     Running   0          1m
# cert-manager-cainjector-xxxxxxxxx-xxxxx    1/1     Running   0          1m
# cert-manager-webhook-xxxxxxxxx-xxxxx       1/1     Running   0          1m

# Check CRDs
kubectl get crd | grep cert-manager
```

---

## 🔧 Configuration

### 1. Let's Encrypt Issuer (Production)

#### ClusterIssuer for Production
```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-prod
spec:
  acme:
    # Production Let's Encrypt server
    server: https://acme-v02.api.letsencrypt.org/directory
    email: admin@example.com
    privateKeySecretRef:
      name: letsencrypt-prod
    solvers:
    - http01:
        ingress:
          class: nginx
    # Alternative: DNS-01 challenge (for wildcard certificates)
    - dns01:
        cloudflare:
          email: admin@example.com
          apiTokenSecretRef:
            name: cloudflare-api-token
            key: api-token
      selector:
        dnsZones:
        - 'example.com'
```

#### ClusterIssuer for Staging (Testing)
```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-staging
spec:
  acme:
    # Staging Let's Encrypt server (higher rate limits)
    server: https://acme-staging-v02.api.letsencrypt.org/directory
    email: admin@example.com
    privateKeySecretRef:
      name: letsencrypt-staging
    solvers:
    - http01:
        ingress:
          class: nginx
```

### 2. Self-Signed Issuer (Development)

```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: selfsigned-issuer
spec:
  selfSigned: {}
```

### 3. CA Issuer (Internal PKI)

```yaml
# First, create a CA certificate
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: my-ca
  namespace: cert-manager
spec:
  isCA: true
  commonName: my-ca
  secretName: my-ca-secret
  privateKey:
    algorithm: ECDSA
    size: 256
  issuerRef:
    name: selfsigned-issuer
    kind: ClusterIssuer
---
# Then create CA Issuer
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: my-ca-issuer
spec:
  ca:
    secretName: my-ca-secret
```

### 4. HashiCorp Vault Issuer

```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: vault-issuer
spec:
  vault:
    server: https://vault.example.com
    path: pki/sign/my-role
    auth:
      kubernetes:
        role: cert-manager
        mountPath: /v1/auth/kubernetes
        secretRef:
          name: cert-manager-vault-token
          key: token
```

---

## 🚀 Usage Examples

### 1. Automatic TLS for Ingress

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: myapp
  annotations:
    cert-manager.io/cluster-issuer: "letsencrypt-prod"
    kubernetes.io/ingress.class: "nginx"
spec:
  tls:
  - hosts:
    - myapp.example.com
    secretName: myapp-tls  # cert-manager will create this secret
  rules:
  - host: myapp.example.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: myapp
            port:
              number: 80
```

### 2. Manual Certificate Request

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: example-com
  namespace: default
spec:
  secretName: example-com-tls
  issuerRef:
    name: letsencrypt-prod
    kind: ClusterIssuer
  commonName: example.com
  dnsNames:
  - example.com
  - www.example.com
  duration: 2160h  # 90 days
  renewBefore: 720h  # Renew 30 days before expiry
```

### 3. Wildcard Certificate

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: wildcard-example-com
  namespace: default
spec:
  secretName: wildcard-example-com-tls
  issuerRef:
    name: letsencrypt-prod
    kind: ClusterIssuer
  commonName: "*.example.com"
  dnsNames:
  - "*.example.com"
  - example.com
```

### 4. mTLS Certificates for Services

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: service-a-cert
  namespace: production
spec:
  secretName: service-a-tls
  issuerRef:
    name: my-ca-issuer
    kind: ClusterIssuer
  commonName: service-a.production.svc.cluster.local
  dnsNames:
  - service-a
  - service-a.production
  - service-a.production.svc
  - service-a.production.svc.cluster.local
  duration: 8760h  # 1 year
  renewBefore: 720h  # Renew 30 days before expiry
  usages:
  - digital signature
  - key encipherment
  - server auth
  - client auth
```

---

## 🔄 Migration from Manual Certificate Management

### Step 1: Install cert-manager (see above)

### Step 2: Create Issuers
```bash
# Apply your chosen issuer configuration
kubectl apply -f letsencrypt-issuer.yaml
```

### Step 3: Create Certificate Resources
```bash
# For each existing certificate, create a Certificate resource
cat <<EOF | kubectl apply -f -
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: existing-cert
  namespace: default
spec:
  secretName: existing-cert-tls  # Use existing secret name
  issuerRef:
    name: letsencrypt-prod
    kind: ClusterIssuer
  commonName: example.com
  dnsNames:
  - example.com
EOF
```

### Step 4: Verify Migration
```bash
# Check certificate status
kubectl get certificate

# Check certificate details
kubectl describe certificate existing-cert

# Verify renewal
kubectl get certificaterequest
```

### Step 5: Decommission Old Scripts
```bash
# Disable old certificate renewal cron jobs
# Remove manual certificate scripts
# Update documentation
```

---

## 📊 Monitoring

### Prometheus Metrics

cert-manager exposes metrics for monitoring:
```yaml
# ServiceMonitor for Prometheus Operator
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: cert-manager
  namespace: cert-manager
spec:
  selector:
    matchLabels:
      app: cert-manager
  endpoints:
  - port: tcp-prometheus-servicemonitor
    interval: 30s
```

### Key Metrics to Monitor
- `certmanager_certificate_expiration_timestamp_seconds` - Certificate expiry time
- `certmanager_certificate_ready_status` - Certificate readiness
- `certmanager_certificate_renewal_timestamp_seconds` - Last renewal time

### Grafana Dashboard
```bash
# Import official cert-manager dashboard
# Dashboard ID: 11001
# https://grafana.com/grafana/dashboards/11001
```

### Alerting Rules
```yaml
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: cert-manager-alerts
  namespace: monitoring
spec:
  groups:
  - name: cert-manager
    interval: 30s
    rules:
    - alert: CertificateExpiringSoon
      expr: |
        certmanager_certificate_expiration_timestamp_seconds - time() < 604800
      for: 1h
      labels:
        severity: warning
      annotations:
        summary: "Certificate {{ $labels.name }} expiring soon"
        description: "Certificate {{ $labels.name }} in namespace {{ $labels.namespace }} expires in less than 7 days"

    - alert: CertificateNotReady
      expr: |
        certmanager_certificate_ready_status == 0
      for: 10m
      labels:
        severity: critical
      annotations:
        summary: "Certificate {{ $labels.name }} not ready"
        description: "Certificate {{ $labels.name }} in namespace {{ $labels.namespace }} is not in ready state"
```

---

## 🔍 Troubleshooting

### Check Certificate Status
```bash
# List all certificates
kubectl get certificate --all-namespaces

# Describe specific certificate
kubectl describe certificate <name> -n <namespace>

# Check certificate request
kubectl get certificaterequest -n <namespace>

# Check challenges (for ACME)
kubectl get challenge -n <namespace>

# Check orders
kubectl get order -n <namespace>
```

### Common Issues

#### 1. Certificate Not Being Issued
```bash
# Check logs
kubectl logs -n cert-manager -l app=cert-manager -f

# Check webhook
kubectl get validatingwebhookconfig
kubectl get mutatingwebhookconfig
```

#### 2. ACME Challenge Failing
```bash
# For HTTP-01 challenges
# Ensure ingress is working and accessible from internet
curl -v http://yourdomain.com/.well-known/acme-challenge/test

# For DNS-01 challenges
# Verify DNS provider credentials
kubectl get secret <dns-provider-secret> -n cert-manager -o yaml
```

#### 3. Certificate Renewal Not Working
```bash
# Check certificate renewal time
kubectl get certificate <name> -o jsonpath='{.status.renewalTime}'

# Force renewal
kubectl delete certificaterequest <name>
# cert-manager will automatically create a new request
```

---

## 🎓 Best Practices

1. **Use ClusterIssuers for Shared Configurations**
   - Namespaced Issuers for namespace-specific needs
   - ClusterIssuers for organization-wide policies

2. **Set Appropriate Renewal Times**
   - Renew Let's Encrypt certs 30 days before expiry
   - Shorter renewal times for internal certs (7-14 days)

3. **Monitor Certificate Expiry**
   - Set up Prometheus alerts
   - Use Grafana dashboards
   - Configure notification channels

4. **Use DNS-01 for Wildcard Certificates**
   - HTTP-01 doesn't support wildcards
   - DNS-01 works for internal services

5. **Test with Staging First**
   - Let's Encrypt has rate limits (50 certs/week)
   - Always test with staging issuer first

6. **Backup CA Secrets**
   - Backup CA issuer secrets regularly
   - Store backups securely
   - Document restoration procedure

7. **Use Separate Issuers per Environment**
   - dev-issuer, staging-issuer, prod-issuer
   - Different policies and limits

---

## 🔄 Integration with Existing Scripts

### Coexistence Strategy

During migration, both systems can coexist:

```bash
# Use cert-manager for new certificates
# Keep manual scripts for existing critical certs

# Gradually migrate:
# Week 1-2: New services use cert-manager
# Week 3-4: Migrate non-critical services
# Week 5-6: Migrate critical services
# Week 7+: Decommission manual scripts
```

### Backup Script Enhancement
```bash
#!/bin/bash
# Enhanced backup script - backs up both manual and cert-manager certs

# Backup manual certs
rsync -a /etc/kubernetes/pki/ /backup/manual-certs/

# Backup cert-manager secrets
kubectl get secret -A -l cert-manager.io/certificate-name -o yaml > /backup/cert-manager-secrets.yaml

# Backup cert-manager CRDs
kubectl get certificate -A -o yaml > /backup/certificates.yaml
kubectl get issuer -A -o yaml > /backup/issuers.yaml
kubectl get clusterissuer -o yaml > /backup/clusterissuers.yaml
```

---

## 📚 Additional Resources

1. [cert-manager Documentation](https://cert-manager.io/docs/)
2. [Let's Encrypt Rate Limits](https://letsencrypt.org/docs/rate-limits/)
3. [ACME Protocol](https://tools.ietf.org/html/rfc8555)
4. [cert-manager GitHub](https://github.com/cert-manager/cert-manager)
5. [Community Slack](https://cert-manager.io/docs/contributing/)

---

**Last Updated**: 2025
**Maintainer**: Ciprian Radulescu
**Version**: 1.0
