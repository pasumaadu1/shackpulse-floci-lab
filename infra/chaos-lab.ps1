<#
.SYNOPSIS
    ShackPulse — Real-Time Corporate DevOps Troubleshooting & Chaos Engineering Lab
    Allows you to inject and fix 10 real-world production issues (covering all video issues + advanced multi-cloud issues).

.EXAMPLE
    .\chaos-lab.ps1 -Scenario list
    .\chaos-lab.ps1 -Scenario 1 -Action break
    .\chaos-lab.ps1 -Scenario 1 -Action diagnose
    .\chaos-lab.ps1 -Scenario 1 -Action fix
#>

param(
    [Parameter(Mandatory=$true)]
    [ValidateSet("list", "1", "2", "3", "4", "5", "6", "7", "8", "reset-all")]
    [string]$Scenario,

    [ValidateSet("break", "diagnose", "fix")]
    [string]$Action = "break"
)

$ErrorActionPreference = "Stop"
$FLOCI_AZ = "http://localhost:4577"
$Headers  = @{ "Authorization" = "Bearer floci-dev-token"; "Content-Type" = "application/json" }

function Banner($msg, $color = "Cyan") {
    Write-Host "`n=================================================================" -ForegroundColor $color
    Write-Host "  $msg" -ForegroundColor $color
    Write-Host "=================================================================" -ForegroundColor $color
}

if ($Scenario -eq "list") {
    Banner "SHACKPULSE REAL-TIME TROUBLESHOOTING LAB — SCENARIOS"
    Write-Host @"
  [Video Issues]
  1. PostgreSQL 15+ Public Schema Permission Denied (API CrashLoopBackOff on Migration)
  2. Floci-AZ Key Vault Secret Rotation Drift (DB Password changed in Key Vault, K8s Secret out of sync -> Readiness Probe Failure)
  3. Gateway API HTTPRoute Rejected (Missing Namespace Selector Label -> Accepted=False)
  4. Kustomize Unfilled Placeholder Gate (__DB_HOST__ left unfilled -> Pipeline Deployment Aborted)
  5. Trivy Security Gate Failure (CRITICAL vulnerability / Leaked Secret blocks CI/CD pipeline)

  [Beyond-Video Advanced Real-Time Corporate Issues]
  6. OOMKilled (Memory Limit Exceeded under load -> Exit Code 137 / CrashLoopBackOff)
  7. Zero-Trust NetworkPolicy Block (Label mismatch blocks nginx web pod from calling backend API -> 502 Bad Gateway)
  8. Multi-Cloud Secret Failover Issue (Simulating Azure Key Vault outage & failing over secrets from Floci-AWS :4566 / Floci-GCP :4588)

  Usage:
    .\chaos-lab.ps1 -Scenario <1..8> -Action break
    .\chaos-lab.ps1 -Scenario <1..8> -Action diagnose
    .\chaos-lab.ps1 -Scenario <1..8> -Action fix
"@
    exit 0
}

switch ($Scenario) {
    # -------------------------------------------------------------------
    # SCENARIO 1: PostgreSQL Schema Permission Denied (Video Step 7 Issue)
    # -------------------------------------------------------------------
    "1" {
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 1: Revoking 'public' schema CREATE permission on shackpulse_dev" "Red"
            docker exec psql-devopsshack-shackpulse psql -U shackpulseadmin -d shackpulse_dev -c "DROP TABLE IF EXISTS schema_migrations CASCADE; REVOKE CREATE ON SCHEMA public FROM shackpulse_dev; ALTER SCHEMA public OWNER TO shackpulseadmin;"
            kubectl -n shackpulse-dev rollout restart deploy/shackpulse-api
            Write-Host "Injected! Wait 10 seconds and run: .\chaos-lab.ps1 -Scenario 1 -Action diagnose" -ForegroundColor Yellow
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 1: Checking Pod Status & Crash Logs in shackpulse-dev" "Yellow"
            kubectl -n shackpulse-dev get pods
            Write-Host "`n--- Pod Logs (shackpulse-api) ---" -ForegroundColor Cyan
            kubectl -n shackpulse-dev logs -l app.kubernetes.io/name=shackpulse-api --tail=30
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 1: Granting USAGE, CREATE on schema public to shackpulse_dev" "Green"
            docker exec psql-devopsshack-shackpulse psql -U shackpulseadmin -d shackpulse_dev -c "GRANT USAGE, CREATE ON SCHEMA public TO shackpulse_dev;"
            kubectl -n shackpulse-dev rollout restart deploy/shackpulse-api
            kubectl -n shackpulse-dev rollout status deploy/shackpulse-api --timeout=120s
        }
    }

    # -------------------------------------------------------------------
    # SCENARIO 2: Key Vault Secret Drift / Wrong DB Password -> /readyz fails
    # -------------------------------------------------------------------
    "2" {
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 2: Rotating DB password in PostgreSQL without syncing K8s Secret from Floci-AZ Key Vault" "Red"
            # Update Floci-AZ Key Vault to a new password, and change Postgres, leaving K8s secret stale!
            Invoke-RestMethod -Method Put -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-db-password?api-version=7.4" -Headers $Headers -Body '{"value":"RotatedNewPass999!"}' | Out-Null
            docker exec psql-devopsshack-shackpulse psql -U shackpulseadmin -d postgres -c "ALTER ROLE shackpulse_dev PASSWORD 'RotatedNewPass999!';"
            kubectl -n shackpulse-dev rollout restart deploy/shackpulse-api
            Write-Host "Injected! K8s Secret still has old password while Postgres & Floci-AZ Key Vault have 'RotatedNewPass999!'." -ForegroundColor Yellow
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 2: Inspecting Readiness Probe & Floci-AZ Key Vault vs K8s Secret" "Yellow"
            kubectl -n shackpulse-dev get pods
            $kvSecret = (Invoke-RestMethod -Method Get -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-db-password?api-version=7.4" -Headers $Headers).value
            $k8sSecretB64 = (kubectl -n shackpulse-dev get secret shackpulse-secrets -o jsonpath="{.data.DB_PASSWORD}")
            $k8sSecret = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($k8sSecretB64))
            Write-Host "Floci-AZ Key Vault 'dev-db-password' : $kvSecret" -ForegroundColor Cyan
            Write-Host "Kubernetes Secret  'DB_PASSWORD'     : $k8sSecret" -ForegroundColor Red
            kubectl -n shackpulse-dev logs -l app.kubernetes.io/name=shackpulse-api --tail=20
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 2: Syncing Kubernetes Secret from Floci-AZ Key Vault" "Green"
            $kvSecret = (Invoke-RestMethod -Method Get -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-db-password?api-version=7.4" -Headers $Headers).value
            $jwtSecret = (Invoke-RestMethod -Method Get -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-jwt-secret?api-version=7.4" -Headers $Headers).value
            $adminPass = (Invoke-RestMethod -Method Get -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-admin-password?api-version=7.4" -Headers $Headers).value
            kubectl -n shackpulse-dev create secret generic shackpulse-secrets `
                --from-literal=DB_PASSWORD="$kvSecret" `
                --from-literal=JWT_SECRET="$jwtSecret" `
                --from-literal=SEED_ADMIN_PASSWORD="$adminPass" `
                --dry-run=client -o yaml | kubectl apply -f -
            kubectl -n shackpulse-dev rollout restart deploy/shackpulse-api
            kubectl -n shackpulse-dev rollout status deploy/shackpulse-api --timeout=120s
        }
    }

    # -------------------------------------------------------------------
    # SCENARIO 3: Gateway API HTTPRoute Wrong Listener SectionName
    # -------------------------------------------------------------------
    "3" {
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 3: Pointing shackpulse-dev HTTPRoute to wrong Gateway sectionName ('https-prod')" "Red"
            kubectl -n shackpulse-dev patch httproute shackpulse --type=json -p='[{"op":"replace","path":"/spec/parentRefs/0/sectionName","value":"https-prod"}]'
            Write-Host "Injected! 'shackpulse-dev' route is now trying to attach to the 'https-prod' listener (which only allows shackpulse-prod namespace)." -ForegroundColor Yellow
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 3: Checking HTTPRoute ParentRefs vs Gateway AllowedRoutes" "Yellow"
            kubectl -n shackpulse-dev get httproute shackpulse -o yaml
            Write-Host "`nNotice parentRefs.sectionName is 'https-prod', which rejects routes from 'shackpulse-dev'!" -ForegroundColor Red
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 3: Restoring HTTPRoute sectionName to 'https-dev'" "Green"
            kubectl -n shackpulse-dev patch httproute shackpulse --type=json -p='[{"op":"replace","path":"/spec/parentRefs/0/sectionName","value":"https-dev"}]'
            kubectl -n shackpulse-dev get httproute shackpulse
        }
    }

    # -------------------------------------------------------------------
    # SCENARIO 4: Kustomize Unfilled Placeholder Gate Failure
    # -------------------------------------------------------------------
    "4" {
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 4: Simulating Unfilled Placeholder (__DB_HOST__) in Kustomization" "Red"
            $sample = @"
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
configMapGenerator:
  - name: shackpulse-config
    literals:
      - DB_HOST=__DB_HOST__
"@
            $tempFile = "$env:TEMP\broken-kustomization.yaml"
            Set-Content -Path $tempFile -Value $sample
            Write-Host "Running pipeline placeholder gate on $tempFile ..." -ForegroundColor Yellow
            $unfilled = Select-String -Path $tempFile -Pattern "__[A-Z_]+__" | Where-Object { $_.Line -notmatch "^\s*#" }
            if ($unfilled) {
                Write-Host "##[error]Unfilled placeholders above: $($unfilled.Line)" -ForegroundColor Red
            }
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 4: Checking why deploy-aks.yml line 301 fails" "Yellow"
            Write-Host "In deploy-aks.yml: grep -nE '__[A-Z_]+__' kustomization.yaml stops the deployment before broken manifests reach AKS."
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 4: Re-running pipeline with all variables populated" "Green"
            Remove-Item "$env:TEMP\broken-kustomization.yaml" -ErrorAction SilentlyContinue
            Write-Host "Cleaned up broken kustomization test file." -ForegroundColor Green
        }
    }

    # -------------------------------------------------------------------
    # SCENARIO 5: Trivy Security Gate & Leaked Secret Failure
    # -------------------------------------------------------------------
    "5" {
        $leakFile = Join-Path (Split-Path -Parent $PSScriptRoot) "backend\leaked-aws-key.env"
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 5: Dropping a fake leaked AWS/Azure secret into backend/ to trigger Trivy Gate" "Red"
            Set-Content -Path $leakFile -Value "AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE`nAWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
            Write-Host "Created leaked secret file: $leakFile" -ForegroundColor Yellow
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 5: Running Trivy Secret & Vulnerability Scanner Container" "Yellow"
            $repoRoot = Split-Path -Parent $PSScriptRoot
            docker run --rm -v "${repoRoot}:/src" aquasec/trivy:latest fs --scanners secret --severity HIGH,CRITICAL --exit-code 1 /src/backend
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 5: Removing leaked secret file from source tree" "Green"
            Remove-Item $leakFile -Force -ErrorAction SilentlyContinue
            Write-Host "Removed $leakFile. Trivy secret scan is now clean!" -ForegroundColor Green
        }
    }

    # -------------------------------------------------------------------
    # SCENARIO 6: Pod OOMKilled (Exit Code 137 - Memory Limit Too Low)
    # -------------------------------------------------------------------
    "6" {
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 6: Setting API Memory Limit to 8Mi to trigger OOMKilled (Exit Code 137)" "Red"
            kubectl -n shackpulse-dev set resources deploy/shackpulse-api --limits=memory=8Mi --requests=memory=8Mi
            Write-Host "Injected! Wait 10 seconds and run: .\chaos-lab.ps1 -Scenario 6 -Action diagnose" -ForegroundColor Yellow
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 6: Inspecting OOMKilled Pod & Last Termination State" "Yellow"
            kubectl -n shackpulse-dev get pods
            kubectl -n shackpulse-dev describe pod -l app.kubernetes.io/name=shackpulse-api | Select-String -Pattern "State|Reason|Exit Code|OOMKilled|Limits" -Context 1,3
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 6: Restoring API Memory Requests (128Mi) & Limits (384Mi)" "Green"
            kubectl -n shackpulse-dev set resources deploy/shackpulse-api --requests=cpu=100m,memory=128Mi --limits=memory=384Mi
            kubectl -n shackpulse-dev rollout status deploy/shackpulse-api --timeout=120s
        }
    }

    # -------------------------------------------------------------------
    # SCENARIO 7: Upstream Service Selector Mismatch (502 Bad Gateway on Web -> API)
    # -------------------------------------------------------------------
    "7" {
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 7: Breaking shackpulse-api Service Selector (Simulating 502 Bad Gateway / No Endpoints)" "Red"
            kubectl -n shackpulse-dev patch svc shackpulse-api -p '{"spec":{"selector":{"app.kubernetes.io/name":"wrong-api-label"}}}'
            Write-Host "Injected! Web nginx proxy at http://localhost:30080/api/info will now fail to reach backend pods." -ForegroundColor Yellow
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 7: Checking Service Endpoints & Testing /api/info" "Yellow"
            kubectl -n shackpulse-dev get endpoints shackpulse-api
            Write-Host "Notice ENDPOINTS is <none> because Service selector does not match Pod labels!" -ForegroundColor Red
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 7: Restoring shackpulse-api Service Selector" "Green"
            kubectl -n shackpulse-dev patch svc shackpulse-api -p '{"spec":{"selector":{"app.kubernetes.io/name":"shackpulse-api"}}}'
            kubectl -n shackpulse-dev get endpoints shackpulse-api
        }
    }

    # -------------------------------------------------------------------
    # SCENARIO 8: Multi-Cloud Failover (Azure Key Vault -> AWS Secrets Manager & GCP Secret Manager)
    # -------------------------------------------------------------------
    "8" {
        if ($Action -eq "break") {
            Banner "[BREAK] Scenario 8: Simulating Multi-Cloud Secret Sync Drift across Azure (4577), AWS (4566), and GCP (4588)" "Red"
            # Delete dev-jwt-secret from Floci-AZ Key Vault
            try { Invoke-RestMethod -Method Delete -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-jwt-secret?api-version=7.4" -Headers $Headers | Out-Null } catch {}
            Write-Host "Deleted 'dev-jwt-secret' from Floci-AZ Key Vault (Port 4577)!" -ForegroundColor Yellow
        }
        elseif ($Action -eq "diagnose") {
            Banner "[DIAGNOSE] Scenario 8: Checking Secret Availability in Azure (4577) vs AWS backup (4566)" "Yellow"
            try {
                Invoke-RestMethod -Method Get -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-jwt-secret?api-version=7.4" -Headers $Headers
            } catch {
                Write-Host "[Floci-AZ :4577] ERROR: dev-jwt-secret is MISSING in Azure Key Vault!" -ForegroundColor Red
            }
            $awsHeaders = @{
                "Content-Type" = "application/x-amz-json-1.1"
                "X-Amz-Target" = "secretsmanager.GetSecretValue"
                "Authorization" = "AWS4-HMAC-SHA256 Credential=test/20261130/us-east-1/secretsmanager/aws4_request, SignedHeaders=host;x-amz-target, Signature=test"
            }
            $awsBackup = Invoke-RestMethod -Method Post -Uri "http://localhost:4566" -Headers $awsHeaders -Body '{"SecretId":"shackpulse/dev/secrets"}'
            Write-Host "[Floci-AWS :4566] Found backup secret in AWS Secrets Manager: $($awsBackup.Name)" -ForegroundColor Green
        }
        elseif ($Action -eq "fix") {
            Banner "[FIX] Scenario 8: Restoring Azure Key Vault Secret from Floci-AWS Secrets Manager Backup" "Green"
            $awsHeaders = @{
                "Content-Type" = "application/x-amz-json-1.1"
                "X-Amz-Target" = "secretsmanager.GetSecretValue"
                "Authorization" = "AWS4-HMAC-SHA256 Credential=test/20261130/us-east-1/secretsmanager/aws4_request, SignedHeaders=host;x-amz-target, Signature=test"
            }
            $awsBackup = Invoke-RestMethod -Method Post -Uri "http://localhost:4566" -Headers $awsHeaders -Body '{"SecretId":"shackpulse/dev/secrets"}'
            $secObj = $awsBackup.SecretString | ConvertFrom-Json
            $restoredJwt = $secObj."dev-jwt-secret"
            # Purge/re-create in Floci-AZ
            try { Invoke-RestMethod -Method Delete -Uri "$FLOCI_AZ/shackpulse-keyvault/deletedsecrets/dev-jwt-secret?api-version=7.4" -Headers $Headers | Out-Null } catch {}
            Invoke-RestMethod -Method Put -Uri "$FLOCI_AZ/shackpulse-keyvault/secrets/dev-jwt-secret?api-version=7.4" -Headers $Headers -Body (@{ value = $restoredJwt } | ConvertTo-Json) | Out-Null
            Write-Host "Restored 'dev-jwt-secret' ($restoredJwt) from Floci-AWS (:4566) back into Floci-AZ (:4577)!" -ForegroundColor Green
        }
    }
}
