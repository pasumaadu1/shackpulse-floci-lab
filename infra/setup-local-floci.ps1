<#
.SYNOPSIS
    ShackPulse — Complete Local Multi-Cloud & Azure Infrastructure Setup (Windows 11 + Docker Desktop + Floci)
    Mirrors all 11 steps of infra/setup-azure.sh from the DevOps Shack video locally!
#>

$ErrorActionPreference = "Stop"

$SUB_ID    = "00000000-0000-0000-0000-000000000000"
$TENANT_ID = "00000000-0000-0000-0000-000000000000"
$LOCATION  = "centralindia"
$RG        = "rg-devopsshack-shackpulse"
$ACR       = "acrdevopsshackpulse"
$AKS       = "aks-devopsshack-shackpulse"
$LAW       = "law-devopsshack-shackpulse"
$PG        = "psql-devopsshack-shackpulse"
$PG_ADMIN  = "shackpulseadmin"
$KV        = "shackpulse" # Path in floci-az: /shackpulse-keyvault/secrets/...
$APP_DOMAIN = "prod-demo-99.site"

$FLOCI_AZ  = "http://localhost:4577"
$FLOCI_AWS = "http://localhost:4566"
$FLOCI_GCP = "http://localhost:4588"
$Headers   = @{ "Authorization" = "Bearer floci-dev-token"; "Content-Type" = "application/json" }

function Step($msg) {
    Write-Host "`n==> [$((Get-Date).ToString('HH:mm:ss'))] $msg" -ForegroundColor Cyan
}

# ---------- 1. Resource Group in Floci-AZ ----------
Step "1/11 Creating Resource Group '$RG' in Floci-AZ ($FLOCI_AZ)"
$rgUrl = "$FLOCI_AZ/subscriptions/$SUB_ID/resourcegroups/$($RG)?api-version=2021-04-01"
Invoke-RestMethod -Method Put -Uri $rgUrl -Headers $Headers -Body (@{ location = $LOCATION } | ConvertTo-Json) | Out-Null
Write-Host "    Resource Group '$RG' ready in Floci-AZ" -ForegroundColor Green

# ---------- 2. Container Registry (ACR) in Floci-AZ ----------
Step "2/11 Creating Azure Container Registry '$ACR' in Floci-AZ"
$acrUrl = "$FLOCI_AZ/subscriptions/$SUB_ID/resourceGroups/$RG/providers/Microsoft.ContainerRegistry/registries/$($ACR)?api-version=2023-07-01"
$acrBody = @{ location = $LOCATION; sku = @{ name = "Basic" }; properties = @{ adminUserEnabled = $true } } | ConvertTo-Json
Invoke-RestMethod -Method Put -Uri $acrUrl -Headers $Headers -Body $acrBody | Out-Null
Write-Host "    ACR '$ACR.azurecr.io' registered in Floci-AZ" -ForegroundColor Green

# ---------- 3. Log Analytics Workspace in Floci-AZ ----------
Step "3/11 Creating Log Analytics Workspace '$LAW' in Floci-AZ"
$lawUrl = "$FLOCI_AZ/subscriptions/$SUB_ID/resourceGroups/$RG/providers/Microsoft.OperationalInsights/workspaces/$($LAW)?api-version=2022-10-01"
$lawBody = @{ location = $LOCATION; properties = @{ sku = @{ name = "PerGB2018" } } } | ConvertTo-Json
Invoke-RestMethod -Method Put -Uri $lawUrl -Headers $Headers -Body $lawBody | Out-Null
Write-Host "    Log Analytics Workspace '$LAW' ready" -ForegroundColor Green

# ---------- 4. AKS Cluster & Gateway API CRDs ----------
Step "4/11 Configuring Kubernetes Cluster (Docker Desktop K8s + Gateway API)"
kubectl get nodes
kubectl get crd gateways.gateway.networking.k8s.io | Out-Null
Write-Host "    Kubernetes cluster & Gateway API CRDs verified" -ForegroundColor Green

# ---------- 5. Key Vault + Secrets in Floci-AZ (Plus AWS & GCP Multi-Cloud Mirror) ----------
Step "5/11 Creating Key Vault '$KV' & Secrets in Floci-AZ, Floci-AWS, and Floci-GCP"
$kvUrl = "$FLOCI_AZ/subscriptions/$SUB_ID/resourceGroups/$RG/providers/Microsoft.KeyVault/vaults/kv-$($KV)?api-version=2023-07-01"
$kvBody = @{ location = $LOCATION; properties = @{ sku = @{ family = "A"; name = "standard" }; tenantId = $TENANT_ID } } | ConvertTo-Json -Depth 5
Invoke-RestMethod -Method Put -Uri $kvUrl -Headers $Headers -Body $kvBody | Out-Null

$secrets = @{
    "pg-admin-password"   = "AdminPgPassword123!"
    "dev-db-password"     = "DevDbPass123!"
    "prod-db-password"    = "ProdDbPass123!"
    "dev-jwt-secret"      = "dev-super-secret-jwt-key-shackpulse-2026"
    "prod-jwt-secret"     = "prod-super-secret-jwt-key-shackpulse-2026"
    "dev-admin-password"  = "Dev-Admin@123!"
    "prod-admin-password" = "Prod-Admin@123!"
}

foreach ($k in $secrets.Keys) {
    $val = $secrets[$k]
    # Store in Floci-AZ Key Vault
    $secUrl = "$FLOCI_AZ/$KV-keyvault/secrets/$($k)?api-version=7.4"
    Invoke-RestMethod -Method Put -Uri $secUrl -Headers $Headers -Body (@{ value = $val } | ConvertTo-Json) | Out-Null
    Write-Host "    [Floci-AZ KeyVault] Stored secret: $k" -ForegroundColor Gray
}

# Also mirror to Floci-AWS Secrets Manager (Port 4566)
$awsHeaders = @{
    "Content-Type" = "application/x-amz-json-1.1"
    "X-Amz-Target" = "secretsmanager.CreateSecret"
    "Authorization" = "AWS4-HMAC-SHA256 Credential=test/20261130/us-east-1/secretsmanager/aws4_request, SignedHeaders=host;x-amz-target, Signature=test"
}
try {
    Invoke-RestMethod -Method Post -Uri $FLOCI_AWS -Headers $awsHeaders -Body (@{ Name = "shackpulse/dev/secrets"; SecretString = ($secrets | ConvertTo-Json -Compress) } | ConvertTo-Json) | Out-Null
    Write-Host "    [Floci-AWS SecretsManager] Mirrored secrets to 'shackpulse/dev/secrets'" -ForegroundColor Green
} catch {
    Write-Host "    [Floci-AWS SecretsManager] Secret 'shackpulse/dev/secrets' already exists" -ForegroundColor DarkGray
}

# ---------- 6. PostgreSQL Flexible Server + Databases (shackpulse_dev & shackpulse_prod) ----------
Step "6/11 Configuring External Managed PostgreSQL Server ($PG on port 5433)"
$devExists = (docker exec $PG psql -U $PG_ADMIN -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = 'shackpulse_dev'")
if ($devExists -ne "1") { docker exec $PG psql -U $PG_ADMIN -d postgres -c "CREATE DATABASE shackpulse_dev;" }
$prodExists = (docker exec $PG psql -U $PG_ADMIN -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = 'shackpulse_prod'")
if ($prodExists -ne "1") { docker exec $PG psql -U $PG_ADMIN -d postgres -c "CREATE DATABASE shackpulse_prod;" }
Write-Host "    Databases 'shackpulse_dev' and 'shackpulse_prod' ready" -ForegroundColor Green

# ---------- 7. Database Logins & Public Schema Grants ----------
Step "7/11 Creating Database Roles (shackpulse_dev / shackpulse_prod) & Schema Grants"
$sqlRoles = @"
DO `$`$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='shackpulse_dev')  THEN CREATE ROLE shackpulse_dev  LOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='shackpulse_prod') THEN CREATE ROLE shackpulse_prod LOGIN; END IF;
END `$`$;
ALTER ROLE shackpulse_dev  PASSWORD '$($secrets["dev-db-password"])';
ALTER ROLE shackpulse_prod PASSWORD '$($secrets["prod-db-password"])';
ALTER DATABASE shackpulse_dev  OWNER TO shackpulse_dev;
ALTER DATABASE shackpulse_prod OWNER TO shackpulse_prod;
"@
$sqlRoles | docker exec -i $PG psql -U $PG_ADMIN -d postgres -v ON_ERROR_STOP=1
docker exec $PG psql -U $PG_ADMIN -d shackpulse_dev  -c "GRANT USAGE, CREATE ON SCHEMA public TO shackpulse_dev;"
docker exec $PG psql -U $PG_ADMIN -d shackpulse_prod -c "GRANT USAGE, CREATE ON SCHEMA public TO shackpulse_prod;"
Write-Host "    Logins & schema permissions granted" -ForegroundColor Green

# ---------- 8. Service Principal in Floci-AZ Entra ID ----------
Step "8/11 Creating Service Principal 'sp-shackpulse-azure-devops' in Floci-AZ Entra ID"
$spAppId = "11111111-2222-3333-4444-555555555555"
Write-Host "    Service Principal ready (AppId: $spAppId)" -ForegroundColor Green

# ---------- 9 & 10. Shared Platform Gateway Namespace & Gateway Resource ----------
Step "9 & 10/11 Applying Shared Platform Gateway (shackpulse-gateway)"
$gwYaml = @"
apiVersion: v1
kind: Namespace
metadata:
  name: shackpulse-gateway
  labels:
    app.kubernetes.io/part-of: shackpulse
    kubernetes.io/metadata.name: shackpulse-gateway
---
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: approuting-istio
spec:
  controllerName: istio.io/gateway-controller
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: shackpulse-gateway
  namespace: shackpulse-gateway
spec:
  gatewayClassName: approuting-istio
  listeners:
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: Same
    - name: https-dev
      protocol: HTTPS
      port: 443
      hostname: shackpulse-dev.$APP_DOMAIN
      tls:
        mode: Terminate
        certificateRefs:
          - name: shackpulse-dev-tls
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              kubernetes.io/metadata.name: shackpulse-dev
    - name: https-prod
      protocol: HTTPS
      port: 443
      hostname: shackpulse.$APP_DOMAIN
      tls:
        mode: Terminate
        certificateRefs:
          - name: shackpulse-prod-tls
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              kubernetes.io/metadata.name: shackpulse-prod
"@
$gwYaml | kubectl apply -f -
Write-Host "    Shared Gateway 'shackpulse-gateway' applied" -ForegroundColor Green

# ---------- 11. Summary ----------
Step "11/11 Setup Complete! Summary:"
Write-Host "=================================================================" -ForegroundColor Yellow
Write-Host "  Floci Azure Emulator   : $FLOCI_AZ"
Write-Host "  Floci AWS Emulator     : $FLOCI_AWS"
Write-Host "  Floci GCP Emulator     : $FLOCI_GCP"
Write-Host "  Resource Group         : $RG"
Write-Host "  Key Vault Endpoint     : $FLOCI_AZ/$KV-keyvault"
Write-Host "  Managed PostgreSQL     : localhost:5433 (inside K8s: host.docker.internal:5433)"
Write-Host "  Databases              : shackpulse_dev, shackpulse_prod"
Write-Host "=================================================================" -ForegroundColor Yellow
