$ErrorActionPreference = "Continue"

$LogFile = "verificationlog.txt"
$ClusterName = "local-cicd"
$ContainerName = "test-inventory"
$ImageTag = "inventory-service:1.0.0-local"

foreach ($cmd in @("mvn", "docker", "kubectl", "k3d", "gh", "curl.exe")) {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        Write-Error "Missing required tool '$cmd'. Install missing tools (e.g. 'winget install Apache.Maven k3d.k3d GitHub.cli') or run 'bash verify.sh' inside GitHub Codespaces."
        exit 1
    }
}

docker info *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Error "Docker daemon is not running. Start Docker Desktop and wait until it is ready, then re-run .\verify.ps1."
    exit 1
}

function Invoke-Step {
    param([scriptblock]$Command, [string]$Label)
    Write-Host "`nPS> $Label"
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed (exit code $LASTEXITCODE): $Label"
    }
}

Start-Transcript -Path $LogFile -Force | Out-Null
try {
    Write-Host "=== Verification Log Started: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')) ==="

    Write-Host "`n=== 1. Stateless Microservice & JUnit 5 Gate ==="
    Invoke-Step { mvn -B clean test } "mvn -B clean test"

    Write-Host "`n=== 2. Multi-Stage Dockerfile & Security ==="
    Invoke-Step { docker build -t $ImageTag . } "docker build -t $ImageTag ."
    docker rm -f $ContainerName *> $null
    Invoke-Step { docker run -d --name $ContainerName -p 8080:8080 -e APP_VERSION=1.0.0-local $ImageTag } "docker run -d --name $ContainerName -p 8080:8080 -e APP_VERSION=1.0.0-local $ImageTag"

    Write-Host "`nWaiting for container HTTP endpoint on :8080..."
    for ($i = 0; $i -lt 20; $i++) {
        curl.exe -sf http://localhost:8080/healthz *> $null
        if ($LASTEXITCODE -eq 0) { break }
        Start-Sleep -Seconds 1
    }

    Invoke-Step { curl.exe -s http://localhost:8080/api/v1/status } "curl.exe -s http://localhost:8080/api/v1/status"
    Write-Host ""
    Invoke-Step { curl.exe -s http://localhost:8080/healthz } "curl.exe -s http://localhost:8080/healthz"
    Write-Host ""
    Invoke-Step { curl.exe -s http://localhost:8080/api/v1/items } "curl.exe -s http://localhost:8080/api/v1/items"
    Write-Host ""
    Invoke-Step { docker exec $ContainerName whoami } "docker exec $ContainerName whoami"
    Invoke-Step { docker rm -f $ContainerName } "docker rm -f $ContainerName"

    Write-Host "`n=== 3. GitHub Actions Pipeline Chaining ==="
    Invoke-Step { gh run list --limit 3 } "gh run list --limit 3"

    Write-Host "`n=== 4. Zero-Downtime K8s Rollout ==="
    k3d cluster delete $ClusterName *> $null
    Invoke-Step { k3d cluster create $ClusterName -p "8081:30080@server:0" --wait } "k3d cluster create $ClusterName -p 8081:30080@server:0 --wait"
    Invoke-Step { k3d image import $ImageTag -c $ClusterName } "k3d image import $ImageTag -c $ClusterName"

    Write-Host "`nPS> (Get-Content k8s/deployment.yaml) -replace 'IMAGE_PLACEHOLDER','$ImageTag' -replace 'VERSION_PLACEHOLDER','1.0.0-local' | kubectl apply -f -"
    (Get-Content k8s/deployment.yaml -Raw).Replace('IMAGE_PLACEHOLDER', $ImageTag).Replace('VERSION_PLACEHOLDER', '1.0.0-local') | kubectl apply -f -
    if ($LASTEXITCODE -ne 0) { throw "kubectl apply failed" }

    Invoke-Step { kubectl rollout status deployment/inventory-service --timeout=120s } "kubectl rollout status deployment/inventory-service --timeout=120s"
    Invoke-Step { kubectl describe deploy inventory-service } "kubectl describe deploy inventory-service"

    Write-Host "`n=== 5. Rollback & Smoke Verification ==="
    Write-Host "`nWaiting for NodePort service on :8081..."
    for ($i = 0; $i -lt 20; $i++) {
        curl.exe -sf http://localhost:8081/api/v1/status *> $null
        if ($LASTEXITCODE -eq 0) { break }
        Start-Sleep -Seconds 1
    }

    Invoke-Step { curl.exe -s http://localhost:8081/api/v1/status } "curl.exe -s http://localhost:8081/api/v1/status"
    Write-Host ""
    Invoke-Step { kubectl set image deployment/inventory-service inventory-service=inventory-service:broken-tag } "kubectl set image deployment/inventory-service inventory-service=inventory-service:broken-tag"
    Start-Sleep -Seconds 5
    Invoke-Step { kubectl get pods -l app=inventory-service -o wide } "kubectl get pods -l app=inventory-service -o wide"
    Invoke-Step { curl.exe -s http://localhost:8081/api/v1/status } "curl.exe -s http://localhost:8081/api/v1/status"
    Write-Host ""
    Invoke-Step { kubectl rollout undo deployment/inventory-service } "kubectl rollout undo deployment/inventory-service"
    Invoke-Step { kubectl rollout status deployment/inventory-service --timeout=120s } "kubectl rollout status deployment/inventory-service --timeout=120s"
    Invoke-Step { kubectl rollout history deploy/inventory-service } "kubectl rollout history deploy/inventory-service"

    Write-Host "`n=== Verification Complete. Saved to $LogFile ==="
}
finally {
    docker rm -f $ContainerName *> $null
    k3d cluster delete $ClusterName *> $null
    Stop-Transcript | Out-Null
}
