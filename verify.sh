#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="verificationlog.txt"
CLUSTER_NAME="local-cicd"
CONTAINER_NAME="test-inventory"
IMAGE_TAG="inventory-service:1.0.0-local"

cleanup() {
  docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
  k3d cluster delete "${CLUSTER_NAME}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

for cmd in mvn docker kubectl k3d gh curl sed; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: '${cmd}' is not installed. Run this in GitHub Codespaces or the DevContainer."
    exit 1
  fi
done

if ! docker info >/dev/null 2>&1; then
  echo "ERROR: Docker daemon is not running. Start Docker and retry."
  exit 1
fi

if ! gh auth status >/dev/null 2>&1 && [ -z "${GITHUB_TOKEN:-}" ]; then
  echo "ERROR: GitHub CLI is not authenticated. Run 'gh auth login' first."
  exit 1
fi

exec > >(tee "${LOG_FILE}") 2>&1

run_cmd() {
  echo ""
  echo "$ $*"
  "$@"
}

echo "=== Verification Log Started: $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="

echo ""
echo "=== 1. Stateless Microservice & JUnit 5 Gate ==="
run_cmd mvn -B clean test

echo ""
echo "=== 2. Multi-Stage Dockerfile & Security ==="
run_cmd docker build -t "${IMAGE_TAG}" .
docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
run_cmd docker run -d --name "${CONTAINER_NAME}" -p 8080:8080 -e APP_VERSION=1.0.0-local "${IMAGE_TAG}"

echo ""
echo "Waiting for container HTTP endpoint on :8080..."
for _ in $(seq 1 20); do
  if curl -sf http://localhost:8080/healthz >/dev/null; then
    break
  fi
  sleep 1
done

run_cmd curl -s http://localhost:8080/api/v1/status
echo ""
run_cmd curl -s http://localhost:8080/healthz
echo ""
run_cmd curl -s http://localhost:8080/api/v1/items
echo ""
run_cmd docker exec "${CONTAINER_NAME}" whoami
run_cmd docker rm -f "${CONTAINER_NAME}"

echo ""
echo "=== 3. GitHub Actions Pipeline Chaining ==="
run_cmd gh run list --limit 3

echo ""
echo "=== 4. Zero-Downtime K8s Rollout ==="
k3d cluster delete "${CLUSTER_NAME}" >/dev/null 2>&1 || true
run_cmd k3d cluster create "${CLUSTER_NAME}" -p "8081:30080@server:0" --wait
run_cmd k3d image import "${IMAGE_TAG}" -c "${CLUSTER_NAME}"

echo ""
echo "$ sed -e \"s|IMAGE_PLACEHOLDER|${IMAGE_TAG}|g\" -e \"s|VERSION_PLACEHOLDER|1.0.0-local|g\" k8s/deployment.yaml | kubectl apply -f -"
sed -e "s|IMAGE_PLACEHOLDER|${IMAGE_TAG}|g" \
    -e "s|VERSION_PLACEHOLDER|1.0.0-local|g" k8s/deployment.yaml | kubectl apply -f -

run_cmd kubectl rollout status deployment/inventory-service --timeout=120s
run_cmd kubectl describe deploy inventory-service

echo ""
echo "=== 5. Rollback & Smoke Verification ==="
echo ""
echo "Waiting for NodePort service on :8081..."
for _ in $(seq 1 20); do
  if curl -sf http://localhost:8081/api/v1/status >/dev/null; then
    break
  fi
  sleep 1
done

run_cmd curl -s http://localhost:8081/api/v1/status
echo ""
run_cmd kubectl set image deployment/inventory-service inventory-service=inventory-service:broken-tag
sleep 5
run_cmd kubectl get pods -l app=inventory-service -o wide
run_cmd curl -s http://localhost:8081/api/v1/status
echo ""
run_cmd kubectl rollout undo deployment/inventory-service
run_cmd kubectl rollout status deployment/inventory-service --timeout=120s
run_cmd kubectl rollout history deploy/inventory-service

echo ""
echo "=== Verification Complete. Saved to ${LOG_FILE} ==="
