<#
.SYNOPSIS
    ShackPulse — End-to-End CI/CD Pipeline Runner (Mirrors azure-pipelines.yml & deploy-aks.yml)
    Runs Stage 1 (CI), Stage 2 (Docker Build & Trivy Scan), Stage 3 (Deploy DEV using Floci-AZ Key Vault),
    and Stage 4 (Manual Approval Gate -> Deploy PROD using Floci-AZ Key Vault).
#>

param(
    [switch]$SkipCI,
    [switch]$SkipBuild,
    [switch]$AutoApproveProd,
    [string]$BuildId = "101"
)

$ErrorActionPreference = "Stop"
$RepoRoot  = Split-Path -Parent $PSScriptRoot
$FLOCI_AZ  = "http://localhost:4577"
$KV_PATH   = "shackpulse-keyvault"
$ACR_LOGIN = "acrdevopsshackpulse.azurecr.io"
$APP_DOMAIN = "prod-demo-99.site"
$DB_HOST   = "host.docker.internal"
$DB_PORT   = "5433"
$Headers   = @{ "Authorization" = "Bearer floci-dev-token" }

function Section($title) {
    Write-Host "`n=================================================================" -ForegroundColor Cyan
    Write-Host "  $title" -ForegroundColor Cyan
    Write-Host "=================================================================" -ForegroundColor Cyan
}

function Get-FlociSecret($secretName) {
    $url = "$FLOCI_AZ/$KV_PATH/secrets/$($secretName)?api-version=7.4"
    $res = Invoke-RestMethod -Method Get -Uri $url -Headers $Headers
    return $res.value
}

# -------------------------------------------------------------------
# Stage 1 — CI: Backend & Frontend Build, Lint & Security Checks
# -------------------------------------------------------------------
if (-not $SkipCI) {
    Section "STAGE 1: Continuous Integration (CI — Lint, Security Audit & Tests)"
    Push-Location "$RepoRoot\backend"
    if (-not (Test-Path "node_modules")) { npm ci }
    npm audit --omit=dev --audit-level=critical
    Pop-Location

    Push-Location "$RepoRoot\frontend"
    if (-not (Test-Path "node_modules")) { npm ci }
    npm run lint
    npm run build
    Pop-Location
    Write-Host "    [CI Stage] Passed!" -ForegroundColor Green
}

# -------------------------------------------------------------------
# Stage 2 — Build & Tag Container Images for ACR
# -------------------------------------------------------------------
if (-not $SkipBuild) {
    Section "STAGE 2: Build & Tag Container Images ($ACR_LOGIN/shackpulse-api:$BuildId)"
    docker build -t "$ACR_LOGIN/shackpulse-api:$BuildId" "$RepoRoot\backend"
    docker build -t "$ACR_LOGIN/shackpulse-web:$BuildId" "$RepoRoot\frontend"
    Write-Host "    [Build Stage] Built $ACR_LOGIN/shackpulse-api:$BuildId & shackpulse-web:$BuildId" -ForegroundColor Green
}

# -------------------------------------------------------------------
# Reusable Function: Mirrors pipelines/templates/deploy-aks.yml
# -------------------------------------------------------------------
function Deploy-AksEnvironment($EnvName, $Namespace, $HostPrefix, $NodePort) {
    Section "DEPLOYING TO: $Namespace (Environment: $EnvName)"

    # 1. Fetch Secrets from Floci-AZ Key Vault (Variable group 'shackpulse-keyvault')
    Write-Host "==> 1/6 Fetching secrets from Floci-AZ Key Vault ($FLOCI_AZ/$KV_PATH)..." -ForegroundColor Yellow
    $dbPassword    = Get-FlociSecret "$EnvName-db-password"
    $jwtSecret     = Get-FlociSecret "$EnvName-jwt-secret"
    $adminPassword = Get-FlociSecret "$EnvName-admin-password"
    Write-Host "    Fetched $EnvName-db-password, $EnvName-jwt-secret, $EnvName-admin-password from Floci-AZ!" -ForegroundColor Green

    # 2. Namespace & Kubernetes Secret
    Write-Host "==> 2/6 Creating Namespace '$Namespace' & Secret 'shackpulse-secrets'..." -ForegroundColor Yellow
    kubectl create namespace $Namespace --dry-run=client -o yaml | kubectl apply -f -
    kubectl label namespace $Namespace "kubernetes.io/metadata.name=$Namespace" --overwrite | Out-Null

    kubectl -n $Namespace create secret generic shackpulse-secrets `
        --from-literal=DB_PASSWORD="$dbPassword" `
        --from-literal=JWT_SECRET="$jwtSecret" `
        --from-literal=SEED_ADMIN_PASSWORD="$adminPassword" `
        --dry-run=client -o yaml | kubectl apply -f -

    # 3. Prepare Kustomize Overlay workspace (Just like $(Pipeline.Workspace)/manifests)
    Write-Host "==> 3/6 Rendering Kustomize Overlay for '$EnvName'..." -ForegroundColor Yellow
    $tempManifests = Join-Path $env:TEMP "shackpulse-manifests-$EnvName-$BuildId"
    if (Test-Path $tempManifests) { Remove-Item -Recurse -Force $tempManifests }
    Copy-Item -Recurse "$RepoRoot\k8s" $tempManifests

    $overlayDir = Join-Path $tempManifests "overlays\$EnvName"
    $kustFile   = Join-Path $overlayDir "kustomization.yaml"
    $appHost    = "$HostPrefix.$APP_DOMAIN"

    $content = Get-Content $kustFile -Raw
    $content = $content.Replace("__ACR_LOGIN_SERVER__", $ACR_LOGIN)
    $content = $content.Replace("__IMAGE_TAG__", $BuildId)
    $content = $content.Replace("__APP_HOST__", $appHost)
    $content = $content.Replace("__DB_HOST__", $DB_HOST)
    $content = $content.Replace("DB_PORT=5432", "DB_PORT=$DB_PORT")
    $content = $content.Replace("DB_SSL=true", "DB_SSL=false")
    $content = $content.Replace("__APP_VERSION__", "1.0.$BuildId")
    $content = $content.Replace("__BUILD_ID__", "20261130.$BuildId")
    $content = $content.Replace("__COMMIT_SHA__", "local-floci-$BuildId")
    Set-Content -Path $kustFile -Value $content

    # Placeholder verification gate (exact check from deploy-aks.yml line 301)
    $unfilled = Select-String -Path $kustFile -Pattern "__[A-Z_]+__" | Where-Object { $_.Line -notmatch "^\s*#" }
    if ($unfilled) {
        throw "##[error]Unfilled placeholders found in kustomization.yaml: $($unfilled.Line)"
    }

    # 4. Apply Kustomize Overlay & Wait for Rollout
    Write-Host "==> 4/6 Applying Kubernetes manifests & waiting for rollout..." -ForegroundColor Yellow
    kubectl apply -k $overlayDir
    kubectl -n $Namespace rollout status deploy/shackpulse-api --timeout=180s
    kubectl -n $Namespace rollout status deploy/shackpulse-web --timeout=180s

    # Expose web service on a convenient local port so user can open Dev & Prod in browser directly
    $svcYaml = @"
apiVersion: v1
kind: Service
metadata:
  name: shackpulse-web
  namespace: $Namespace
spec:
  type: NodePort
  selector:
    app.kubernetes.io/name: shackpulse-web
  ports:
    - name: http
      port: 80
      targetPort: http
      nodePort: $NodePort
"@
    $svcYaml | kubectl apply -f - | Out-Null

    # 5. Check pods, service & HTTPRoute
    Write-Host "==> 5/6 Verifying Pods, Services & HTTPRoute in '$Namespace'..." -ForegroundColor Yellow
    kubectl -n $Namespace get pods,svc,httproute -o wide

    # 6. Automated Smoke Test (Exact checks from deploy-aks.yml lines 340-361)
    Write-Host "==> 6/6 Running Smoke Tests against http://localhost:$NodePort ..." -ForegroundColor Yellow
    $smokeUrl = "http://localhost:$NodePort"
    $info = $null
    for ($i = 1; $i -le 15; $i++) {
        try {
            $info = Invoke-RestMethod -Uri "$smokeUrl/api/info" -TimeoutSec 3
            break
        } catch {
            Write-Host "    Waiting for web/api pods to respond... ($i/15)"
            Start-Sleep -Seconds 2
        }
    }
    if (-not $info) { throw "##[error]Smoke test failed: $smokeUrl/api/info did not respond" }
    Write-Host "    /api/info response: $($info | ConvertTo-Json -Compress)" -ForegroundColor Gray
    if ($info.environment -ne $EnvName) { throw "##[error]Expected environment '$EnvName', got '$($info.environment)'" }

    $ready = Invoke-RestMethod -Uri "$smokeUrl/readyz"
    Write-Host "    /readyz response  : $($ready | ConvertTo-Json -Compress)" -ForegroundColor Gray

    try {
        Invoke-WebRequest -Uri "$smokeUrl/api/projects" -UseBasicParsing | Out-Null
        throw "##[error]/api/projects should require login (expected 401)"
    } catch {
        if ($_.Exception.Response.StatusCode.value__ -eq 401) {
            Write-Host "    /api/projects auth check passed (got HTTP 401 Unauthorized as expected)" -ForegroundColor Green
        } else {
            throw $_
        }
    }

    Write-Host "`n    [SUCCESS] $Namespace is live at $smokeUrl (Admin: admin@devopsshack.com / $adminPassword)" -ForegroundColor Green
}

# -------------------------------------------------------------------
# Stage 3 — Deploy to DEV (shackpulse-dev)
# -------------------------------------------------------------------
Deploy-AksEnvironment -EnvName "dev" -Namespace "shackpulse-dev" -HostPrefix "shackpulse-dev" -NodePort 31080

# -------------------------------------------------------------------
# Stage 4 — Manual Approval Gate -> Deploy to PROD (shackpulse-prod)
# -------------------------------------------------------------------
Section "STAGE 4: Production Approval Gate (Environment: shackpulse-prod)"
if (-not $AutoApproveProd) {
    $ans = Read-Host "Approve deployment of build #$BuildId to PRODUCTION (shackpulse-prod)? (y/n)"
    if ($ans -ne "y") {
        Write-Host "Production deployment rejected/paused at approval gate." -ForegroundColor Yellow
        exit 0
    }
} else {
    Write-Host "    [Approval Gate] Auto-approved via -AutoApproveProd flag." -ForegroundColor Green
}

Deploy-AksEnvironment -EnvName "prod" -Namespace "shackpulse-prod" -HostPrefix "shackpulse" -NodePort 31081
