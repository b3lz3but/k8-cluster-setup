# Kubernetes Security Best Practices Guide

## Overview
This guide provides security recommendations for Kubernetes clusters deployed using the k8-cluster-setup tools, based on 2025 industry standards and best practices.

---

## 🔐 Core Security Principles

### 1. Role-Based Access Control (RBAC)

#### Enable RBAC (Default in kubeadm)
```yaml
apiVersion: kubeadm.k8s.io/v1beta3
kind: ClusterConfiguration
authorization:
  mode: RBAC
```

#### Create Least-Privilege Service Accounts
```bash
# Example: Create read-only service account for monitoring
kubectl create serviceaccount monitoring-reader -n monitoring
kubectl create clusterrolebinding monitoring-reader \
  --clusterrole=view \
  --serviceaccount=monitoring:monitoring-reader
```

#### Sample RBAC Policy
```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  namespace: production
  name: pod-reader
rules:
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: read-pods
  namespace: production
subjects:
- kind: User
  name: jane
  apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: Role
  name: pod-reader
  apiGroup: rbac.authorization.k8s.io
```

### 2. Pod Security Standards (PSS)

#### Configure Pod Security Admission
```yaml
apiVersion: apiserver.config.k8s.io/v1
kind: AdmissionConfiguration
plugins:
- name: PodSecurity
  configuration:
    apiVersion: pod-security.admission.config.k8s.io/v1
    kind: PodSecurityConfiguration
    defaults:
      enforce: "restricted"
      enforce-version: "latest"
      audit: "restricted"
      audit-version: "latest"
      warn: "restricted"
      warn-version: "latest"
    exemptions:
      usernames: []
      runtimeClasses: []
      namespaces: [kube-system, monitoring]
```

#### Apply PSS to Namespaces
```bash
# Baseline policy (minimal restrictions)
kubectl label namespace my-namespace pod-security.kubernetes.io/enforce=baseline

# Restricted policy (highly restricted)
kubectl label namespace production pod-security.kubernetes.io/enforce=restricted

# Audit mode (log violations without blocking)
kubectl label namespace staging pod-security.kubernetes.io/audit=restricted
```

#### Example Restricted Pod
```yaml
apiVersion: v1
kind: Pod
metadata:
  name: secure-app
spec:
  securityContext:
    runAsNonRoot: true
    runAsUser: 1000
    fsGroup: 2000
    seccompProfile:
      type: RuntimeDefault
  containers:
  - name: app
    image: myapp:latest
    securityContext:
      allowPrivilegeEscalation: false
      readOnlyRootFilesystem: true
      capabilities:
        drop:
        - ALL
    resources:
      limits:
        memory: "512Mi"
        cpu: "500m"
      requests:
        memory: "256Mi"
        cpu: "250m"
```

### 3. Network Policies

#### Default Deny All Traffic
```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: production
spec:
  podSelector: {}
  policyTypes:
  - Ingress
  - Egress
```

#### Allow Specific Traffic
```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-frontend-to-backend
  namespace: production
spec:
  podSelector:
    matchLabels:
      app: backend
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          app: frontend
    ports:
    - protocol: TCP
      port: 8080
```

#### Allow DNS
```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: production
spec:
  podSelector: {}
  policyTypes:
  - Egress
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          name: kube-system
    ports:
    - protocol: UDP
      port: 53
```

### 4. Secrets Management

#### Use External Secrets Operator
```bash
# Install External Secrets Operator
helm repo add external-secrets https://charts.external-secrets.io
helm install external-secrets \
  external-secrets/external-secrets \
  -n external-secrets-system \
  --create-namespace
```

#### Encrypt Secrets at Rest
```yaml
# Enable encryption at rest in kubeadm config
apiVersion: kubeadm.k8s.io/v1beta3
kind: ClusterConfiguration
apiServer:
  extraArgs:
    encryption-provider-config: /etc/kubernetes/enc/encryption-config.yaml
  extraVolumes:
  - name: encryption-config
    hostPath: /etc/kubernetes/enc
    mountPath: /etc/kubernetes/enc
```

#### Example Encryption Config
```yaml
apiVersion: apiserver.config.k8s.io/v1
kind: EncryptionConfiguration
resources:
  - resources:
      - secrets
    providers:
      - aescbc:
          keys:
            - name: key1
              secret: <base64-encoded-secret>
      - identity: {}
```

#### Best Practices for Secrets
```bash
# Never commit secrets to git
echo "*.secret" >> .gitignore

# Use sealed-secrets for GitOps
helm install sealed-secrets sealed-secrets/sealed-secrets -n kube-system

# Rotate secrets regularly
kubectl create secret generic my-secret --from-literal=password=newpass --dry-run=client -o yaml | kubectl apply -f -
```

### 5. Container Image Security

#### Use Image Pull Secrets
```bash
kubectl create secret docker-registry regcred \
  --docker-server=<your-registry-server> \
  --docker-username=<your-name> \
  --docker-password=<your-pword> \
  --docker-email=<your-email>
```

#### Scan Images for Vulnerabilities
```bash
# Using Trivy
trivy image myapp:latest

# Using Snyk
snyk container test myapp:latest
```

#### Use Image Policy Webhook
```yaml
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingWebhookConfiguration
metadata:
  name: image-policy-webhook
webhooks:
- name: image-policy.example.com
  rules:
  - apiGroups: [""]
    apiVersions: ["v1"]
    operations: ["CREATE", "UPDATE"]
    resources: ["pods"]
```

### 6. Audit Logging

#### Enable Audit Logging
```yaml
apiVersion: kubeadm.k8s.io/v1beta3
kind: ClusterConfiguration
apiServer:
  extraArgs:
    audit-policy-file: /etc/kubernetes/audit-policy.yaml
    audit-log-path: /var/log/kubernetes/audit/audit.log
    audit-log-maxage: "30"
    audit-log-maxbackup: "10"
    audit-log-maxsize: "100"
  extraVolumes:
  - name: audit-policy
    hostPath: /etc/kubernetes/audit-policy.yaml
    mountPath: /etc/kubernetes/audit-policy.yaml
    readOnly: true
  - name: audit-logs
    hostPath: /var/log/kubernetes/audit
    mountPath: /var/log/kubernetes/audit
```

#### Sample Audit Policy
```yaml
apiVersion: audit.k8s.io/v1
kind: Policy
rules:
  # Log all requests at the Metadata level
  - level: Metadata
    omitStages:
      - RequestReceived
  # Log secrets changes at RequestResponse level
  - level: RequestResponse
    resources:
    - group: ""
      resources: ["secrets"]
  # Log pod exec/attach requests
  - level: Request
    resources:
    - group: ""
      resources: ["pods/exec", "pods/attach"]
```

### 7. etcd Security

#### Secure etcd
```yaml
apiVersion: kubeadm.k8s.io/v1beta3
kind: ClusterConfiguration
etcd:
  local:
    extraArgs:
      client-cert-auth: "true"
      peer-client-cert-auth: "true"
      auto-tls: "false"
```

#### Backup etcd Regularly
```bash
#!/bin/bash
# etcd backup script
ETCDCTL_API=3 etcdctl snapshot save /backup/etcd-snapshot-$(date +%Y%m%d-%H%M%S).db \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key

# Keep only last 7 days of backups
find /backup -name "etcd-snapshot-*.db" -mtime +7 -delete
```

---

## 🛡️ Advanced Security Measures

### 1. Service Mesh (Istio)

```bash
# Install Istio
curl -L https://istio.io/downloadIstio | sh -
cd istio-*
export PATH=$PWD/bin:$PATH
istioctl install --set profile=default -y

# Enable sidecar injection
kubectl label namespace default istio-injection=enabled
```

### 2. Runtime Security (Falco)

```bash
# Install Falco
helm repo add falcosecurity https://falcosecurity.github.io/charts
helm install falco falcosecurity/falco \
  --namespace falco --create-namespace
```

### 3. Admission Controllers

```bash
# Enable recommended admission controllers
--enable-admission-plugins=NodeRestriction,PodSecurityPolicy,ResourceQuota,LimitRanger
```

---

## ✅ Security Checklist

### Cluster Setup
- [ ] RBAC enabled
- [ ] Pod Security Standards configured
- [ ] Network policies in place
- [ ] Audit logging enabled
- [ ] etcd encryption enabled
- [ ] Certificate rotation automated

### Application Deployment
- [ ] Non-root containers
- [ ] Read-only root filesystems
- [ ] Resource limits defined
- [ ] Security contexts configured
- [ ] Image scanning performed
- [ ] Secrets externalized

### Operations
- [ ] Regular security updates
- [ ] Certificate monitoring
- [ ] Audit log review
- [ ] Backup verification
- [ ] Incident response plan
- [ ] Access reviews

---

## 📚 References

1. [Kubernetes Security Best Practices 2025](https://kubernetes.io/docs/concepts/security/)
2. [CIS Kubernetes Benchmark](https://www.cisecurity.org/benchmark/kubernetes)
3. [NSA/CISA Kubernetes Hardening Guide](https://www.nsa.gov/Press-Room/News-Highlights/Article/Article/2716980/)
4. [Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
5. [Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/)

---

**Last Updated**: 2025
**Maintainer**: Ciprian Radulescu
