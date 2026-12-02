# Inventory Service — Cloud-Native CI/CD Pipeline

Spring Boot 3.2.5 (Java 17) microservice demonstrating a 3-stage CI/CD pipeline with JUnit 5 quality gates, multi-stage Docker packaging, GHCR publishing, and rolling Kubernetes (`k3d`) deployments.

## Endpoints

- `GET /api/v1/status` — Service metadata (`service`, `status`, `version` from `APP_VERSION`)
- `GET /healthz` — Kubernetes readiness and liveness probe (`{"probe":"READY"}`)
- `GET /api/v1/items` — Static catalog items (`SKU-101`, `SKU-102`)

## Local Build & Tests

```bash
mvn -B clean test
```

## Multi-Stage Docker Verification

```bash
docker build -t inventory-service:1.0.0-local .
docker run -d --name test-inventory -p 8080:8080 -e APP_VERSION=1.0.0-local inventory-service:1.0.0-local
curl -s http://localhost:8080/api/v1/status
curl -s http://localhost:8080/api/v1/items
docker exec test-inventory whoami   # Expected: appuser
docker rm -f test-inventory
```

## Local k3d Deployment & Rollback Drill

```bash
# Create k3d cluster and import image
k3d cluster create local-cicd -p "8081:30080@server:0" --wait
k3d image import inventory-service:1.0.0-local -c local-cicd

# Apply manifest and verify rollout
sed -e "s|IMAGE_PLACEHOLDER|inventory-service:1.0.0-local|g" \
    -e "s|VERSION_PLACEHOLDER|1.0.0-local|g" k8s/deployment.yaml | kubectl apply -f -
kubectl rollout status deployment/inventory-service
curl -s http://localhost:8081/api/v1/status

# Fault-injection & rollback drill
kubectl set image deployment/inventory-service inventory-service=inventory-service:broken-tag
kubectl get pods
curl -s http://localhost:8081/api/v1/status   # Healthy pods keep serving traffic
kubectl rollout undo deployment/inventory-service
kubectl rollout history deploy/inventory-service
```

## GitHub Push & Quality Gate Drill

```bash
# Initial green pipeline run on main
git init -b main
git add .
git commit -m "feat: initial CI/CD pipeline for inventory-service"
git remote add origin https://github.com/<your-username>/<your-repo>.git
git push -u origin main
gh run watch

# Quality gate failure drill on PR
git checkout -b test/broken-status
# Change "OPERATIONAL" to "DEGRADED" in InventoryApplication.java without updating tests
git add src/main/java/com/cloudlab/inventory/InventoryApplication.java
git commit -m "break status on purpose"
git push -u origin test/broken-status
gh pr create --fill
gh pr checks --watch
```
