# ShackPulse + Floci Multi-Cloud Lab — Forward Deployed Engineer (FDE) Progress Summary

இந்த ஆவணம், **Forward Deployed Engineer (FDE)** இலக்கின்படி (`Requirements → Architecture → Development → Integration → Deployment`) மற்றும் **5-Layer Full-Stack Architecture** அடிப்படையில், இதுவரை நாம் உங்கள் **Windows 11 + Docker Desktop + Floci** கணினியில் கட்டி முடித்துள்ள முழுமையான Corporate DevOps Lab-ஐ விளக்குகிறது.

---

## 1. உங்கள் FDE இலக்குடன் இது எவ்வாறு பொருந்துகிறது? (5-Layer Full-Stack Mapping)

| அடுக்கு (Layer) | FDE தேவை (Goal) | நாம் செயல்படுத்திய தீர்வு (What We Built & Verified) |
| :--- | :--- | :--- |
| **1. Requirements** | வாடிக்கையாளரின் (Corporate) உண்மையான சிக்கலைப் புரிந்து தீர்வு காணுதல் | **ShackPulse** (Project Tracking, Client Portal, Role-Based Access & Admin Approval Workflow) செயலியை Dev & Prod என இரு தனித்தனி சூழல்களில் இயக்கி, Production-ல் வரும் 8 முக்கிய சிக்கல்களைச் சோதிக்கும் Lab அமைக்கப்பட்டது. |
| **2. Application Layer** | Frontend, Backend APIs, Containerization | • **Backend:** Node.js 22 + Express 5 (`acrdevopsshackpulse.azurecr.io/shackpulse-api:101`)<br>• **Frontend:** React 19 + Vite + Unprivileged nginx (`acrdevopsshackpulse.azurecr.io/shackpulse-web:101`)<br>• **Live URLs:** Dev (`http://localhost:31080`) & Prod (`http://localhost:31081`) |
| **3. Data Layer** | External Managed Database & Isolation | • Kubernetes கிளஸ்டருக்கு வெளியே தனி Docker கண்டெய்னரில் **PostgreSQL 16.16** (`psql-devopsshack-shackpulse` on Port `5433`)<br>• `shackpulse_dev` & `shackpulse_prod` என இரு தனித்தனி டேட்டாபேஸ்கள் மற்றும் தனி Roles (`shackpulse_dev`, `shackpulse_prod`) |
| **4. Infrastructure Layer** | Multi-Cloud Emulation (Floci) + Kubernetes | • **Floci Azure (`floci-az`):** Port `4577` (UI: `4500`, `4577/_floci/ui`) — Resource Group, ACR, Key Vault, Log Analytics, Entra ID<br>• **Floci AWS (`floci-aws`):** Port `4566` (UI: `4566/_floci/ui`) — Secrets Manager Backup<br>• **Floci GCP (`floci-gcp`):** Port `4588` (Health: `4588/_floci/health`)<br>• **Kubernetes:** Docker Desktop K8s + Gateway API CRDs + Kustomize (`dev` & `prod` overlays) + `NetworkPolicy` + `HPA` + `PDB` |
| **5. Operations & Security** | CI/CD, Secret Management, Chaos Testing & GitHub | • **CI/CD Runner:** `pipelines/run-local-pipeline.ps1` (Lint, Audit, Build, Key Vault Secret Fetch, Kustomize Deploy, Approval Gate, Smoke Tests)<br>• **Chaos Lab:** `infra/chaos-lab.ps1` (8 Real-Time Production Issues: `break` → `diagnose` → `fix`)<br>• **GitHub:** `https://github.com/pasumaadu1/shackpulse-floci-lab` |

---

## 2. இதுவரை நாம் செய்த அனைத்துப் படிகள் (Step-by-Step Completion)

1. **Repository Clone & GitHub Migration (`pasumaadu1`):**
   * மூலப் புராஜெக்ட் `C:\Users\kaavannan karuppaiya\.gemini\antigravity\scratch\shackpulse-lab` கோப்புறையில் Clone செய்யப்பட்டது.
   * உங்கள் தனிப்பட்ட GitHub கணக்கில் (**`pasumaadu1`**) **`shackpulse-floci-lab`** என்ற புதிய Repository உருவாக்கப்பட்டது.
   * `origin` → `https://github.com/pasumaadu1/shackpulse-floci-lab.git` எனவும், `upstream` → மூல வீடியோ Repo-வாகவும் அமைக்கப்பட்டு Code Push செய்யப்பட்டது.

2. **Multi-Cloud Local Emulators (`docker-compose.floci.yml`):**
   * **Floci-AZ (`4577`):** Azure Key Vault, ACR, Resource Group, Log Analytics ஆகியவற்றை Local-ஆக Emulate செய்கிறது.
   * **Floci-AWS (`4566`):** AWS Secrets Manager-ல் Dev ரகசியங்களின் Backup-ஐச் சேமிக்கிறது (Multi-Cloud Failover சோதனைக்காக).
   * **Floci-GCP (`4588`):** GCP சேவைகளுக்கான Local Emulator.
   * **Managed PostgreSQL (`5433`):** வீடியோவில் உள்ள Azure Flexible Server-க்குப் பதிலாக, கிளஸ்டருக்கு வெளியே இயங்கும் உண்மையான PostgreSQL 16 சர்வர்.

3. **Infrastructure Automation (`infra/setup-local-floci.ps1`):**
   * வீடியோவின் `infra/setup-azure.sh`-ல் உள்ள 11 படிகளையும் உள்ளூர் சூழலில் இயக்கியது:
     * Resource Group (`rg-devopsshack-shackpulse`), ACR, Log Analytics உருவாக்கம்.
     * Kubernetes Gateway API CRDs & Shared Gateway (`shackpulse-gateway`) நிறுவல்.
     * Floci-AZ Key Vault (`/shackpulse-keyvault`)-ல் `dev/prod-db-password`, `jwt-secret`, `admin-password` சேமிப்பு + Floci-AWS Secrets Manager-க்கு நகலெடுப்பு.
     * `shackpulse_dev` & `shackpulse_prod` டேட்டாபேஸ்கள் மற்றும் `public` schema அனுமதிகள் (`GRANT USAGE, CREATE`).

4. **CI/CD Pipeline Execution (`pipelines/run-local-pipeline.ps1`):**
   * Backend & Frontend Docker Images (`:101`) உருவாக்கப்பட்டன.
   * Floci-AZ Key Vault-லிருந்து ரகசியங்களை எடுத்து `shackpulse-dev` (Port `31080`) மற்றும் Approval Gate வழியாக `shackpulse-prod` (Port `31081`) ஆகிய இரு சூழல்களிலும் Deploy செய்யப்பட்டு `/api/info`, `/readyz`, `/api/projects` (HTTP 401) Smoke Tests அனைத்தும் வெற்றி பெற்றன.

5. **Real-Time Troubleshooting Lab (`infra/chaos-lab.ps1`):**
   * வீடியோவில் உள்ள பிழைகள் + கூடுதல் Real-Time Production சிக்கல்கள் (மொத்தம் **8 Scenarios**) உருவாக்கப்பட்டுள்ளன:
     1. PostgreSQL `public` Schema Permission Denied (`CrashLoopBackOff`)
     2. Key Vault Secret Rotation Drift (`/readyz` Failure)
     3. Gateway API `HTTPRoute` Listener Mismatch
     4. Kustomize Unfilled Placeholder Gate (`__DB_HOST__`)
     5. Trivy Security Gate Failure (Leaked Secret Detection)
     6. Pod `OOMKilled` (Exit Code 137)
     7. Service Selector Mismatch (`502 Bad Gateway` / Missing Endpoints)
     8. Multi-Cloud Secret Failover (Azure `:4577` → AWS `:4566` Recovery)

---

## 3. அடுத்து என்ன செய்யலாம்? (Next Hands-On Experiments)

PowerShell-ல் கீழ்க்காணும் கமாண்டுகளை இயக்கி ஒவ்வொரு Real-Time சிக்கலையும் நீங்களே உடைத்து (`break`), ஆய்வு செய்து (`diagnose`), சரிசெய்து (`fix`) பழகலாம்:

```powershell
cd "C:\Users\kaavannan karuppaiya\.gemini\antigravity\scratch\shackpulse-lab\infra"

# அனைத்து Scenarios பட்டியலைப் பார்க்க:
.\chaos-lab.ps1 -Scenario list

# உதாரணம்: Scenario 1 (PostgreSQL Schema Permission CrashLoopBackOff)
.\chaos-lab.ps1 -Scenario 1 -Action break
.\chaos-lab.ps1 -Scenario 1 -Action diagnose
.\chaos-lab.ps1 -Scenario 1 -Action fix
```
