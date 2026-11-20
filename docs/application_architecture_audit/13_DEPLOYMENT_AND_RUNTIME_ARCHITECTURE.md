# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 13. Deployment & Runtime Architecture

---

### 1. Environment Classification

The application exhibits three distinct deployment architectures:
1. **Active Production Cloud Topology (Verified Active):** Android Flutter Clients communicating via HTTPS with a FastAPI container on Render PaaS (`https://coir-mill.onrender.com`), querying Hostinger Remote MySQL (`193.203.184.96:3306`).
2. **Local Developer Runtime:** Flutter running locally (Windows desktop/Android emulator) against local SQLite and/or local Uvicorn development server.
3. **Containerized VPS Deployment Topology (Configuration-Based; Runtime Not Verified):** Multi-container Docker Compose stack (`docker-compose.prod.yml`) targeting Hostinger VPS `am.veininfotech.com` with Nginx and Certbot SSL.

---

### 2. Active Cloud Production Architecture (Verified Active)

```mermaid
flowchart TD
    subgraph MobileClients ["Operator Devices"]
        APP1["Mobile Device 1<br/>(SSMS_Account_Manager.apk)<br/>SQLite: ssms.db"]
        APP2["Mobile Device 2<br/>(SSMS_Account_Manager.apk)<br/>SQLite: ssms.db"]
    end

    subgraph RenderPaaS ["Render Cloud PaaS (Oregon/Frankfurt)"]
        RENDER_ROUTER["Render Edge Router & SSL<br/>(TLS 1.3 Termination)"]
        FASTAPI_APP["FastAPI Docker Container<br/>(https://coir-mill.onrender.com)<br/>Uvicorn Worker"]
        RENDER_ROUTER --> FASTAPI_APP
    end

    subgraph HostingerDB ["Hostinger Managed Database Tier"]
        MYSQL_SERVER["Hostinger MySQL Server<br/>IP: 193.203.184.96:3306<br/>Database: u528000132_ssms_db"]
    end

    APP1 <==>|HTTPS / REST API| RENDER_ROUTER
    APP2 <==>|HTTPS / REST API| RENDER_ROUTER
    FASTAPI_APP <==>|TCP Socket (Port 3306)<br/>SQLAlchemy Connection Pool| MYSQL_SERVER
```

#### Verified Active Production Configuration Details
* **Frontend Mobile Client:**
  * Binary: `SSMS_Account_Manager_v1.apk` (62.5 MB).
  * Target Platform: Android 7.0+ (API Level 24+).
  * Android Manifest Permissions:
    * `android.permission.INTERNET`: Required for cloud synchronization.
    * `android.permission.ACCESS_NETWORK_STATE`: Required by `connectivity_plus` to detect network status.
    * `android.permission.READ_EXTERNAL_STORAGE` / `WRITE_EXTERNAL_STORAGE`: Required for PDF invoice downloads.
  * Default API URL: Hardcoded default [`https://coir-mill.onrender.com`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L11).
  * Auto-Sanitization: [`ApiService.initBaseUrl`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/api_service.dart#L20) explicitly overwrites any stored references to `veininfotech.com` with `https://coir-mill.onrender.com`.
* **Backend Web Application:**
  * Service Provider: Render Cloud PaaS.
  * Public Endpoint: `https://coir-mill.onrender.com`.
  * Framework: FastAPI running on Uvicorn.
  * Cold Start Resilience: Because free-tier Render instances spin down after inactivity, [`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L229) configures a **45-second HTTP timeout** on initial ping checks (`checkServerHealth`) to allow sleeping instances time to wake up without failing sync.
* **Database Host:**
  * Provider: Hostinger VPS / Cloud Managed MySQL.
  * Host Address: `193.203.184.96`.
  * Port: `3306`.
  * Database Name: `u528000132_ssms_db`.
  * Table Count: 48 tables.

---

### 3. Containerized VPS Architecture (Configuration-Based; Runtime Not Verified)

The repository contains scripts and Docker Compose configurations targeting a private Hostinger VPS at domain `am.veininfotech.com`. *(Note: This configuration was prepared in scripts but is currently superseded by the Render PaaS deployment)*.

```mermaid
flowchart TD
    subgraph HostingerVPS ["Hostinger VPS (am.veininfotech.com)"]
        NGINX["Nginx Alpine Container<br/>(Ports 80 & 443)<br/>SSL: Certbot Let's Encrypt"]
        API["FastAPI App Container<br/>(ssms_prod_fastapi:8000)"]
        UPLOADS_VOL[("Mounted Host Volume<br/>./backend/uploads")]
        
        NGINX -->|proxy_pass :8000| API
        NGINX -->|alias /uploads/| UPLOADS_VOL
        API <--> UPLOADS_VOL
    end

    REMOTE_MYSQL[("Remote Hostinger MySQL<br/>u528000132_ssms_db")]
    API <--> REMOTE_MYSQL
```

#### Configuration Files Analyzed:
1. **[`docker-compose.prod.yml`](file:///c:/work/SampleApps/ssms_account_manager/docker-compose.prod.yml):**
   * Service `api`: Builds from `./backend/Dockerfile`, container `ssms_prod_fastapi`, mounts `./backend/uploads:/app/uploads`.
   * Service `nginx`: Uses `nginx:alpine`, binds ports `80:80` and `443:443`, mounts `./nginx/nginx.conf` and `./certbot/conf`.
2. **[`nginx/nginx.conf`](file:///c:/work/SampleApps/ssms_account_manager/nginx/nginx.conf):**
   * Configures HTTP port 80 to redirect unconditionally to HTTPS `https://am.veininfotech.com$request_uri`.
   * Maps TLS certificates at `/etc/letsencrypt/live/am.veininfotech.com/fullchain.pem`.
   * Proxies all traffic to `http://api:8000` with headers `Host`, `X-Real-IP`, `X-Forwarded-For`, `X-Forwarded-Proto`.
   * Proxies `/uploads/` directly from static volume `/app/uploads/`.
3. **[`deploy_to_hostinger.ps1`](file:///c:/work/SampleApps/ssms_account_manager/deploy_to_hostinger.ps1):**
   * Zips `./backend`, transfers via SCP to `root@am.veininfotech.com:/root/backend.zip`, unzips on VPS, runs `docker-compose.prod.yml build` and `up -d`, runs Alembic migrations (`alembic upgrade head`), and runs `seed_legacy.py`.

---

### 4. Backup & Disaster Recovery Architecture

* **Database Backup in Repo:**  
  The repository root contains [`coir_mill_master_backup.sql`](file:///c:/work/SampleApps/ssms_account_manager/coir_mill_master_backup.sql) (1,257,165 bytes / 1.25 MB). This file contains a complete MySQL schema and data snapshot of the legacy database prior to multi-tenant partitioning.
* **Disaster Recovery Rollback:**  
  Documented in [`ROLLBACK_AND_RESTORE_GUIDE.md`](file:///c:/work/SampleApps/ssms_account_manager/ROLLBACK_AND_RESTORE_GUIDE.md). If cloud MySQL suffers corruption, the database can be restored via:
  ```bash
  mysql -h 193.203.184.96 -u <user> -p u528000132_ssms_db < coir_mill_master_backup.sql
  ```
* **Client-Side Data Redundancy:**  
  Because every client device maintains a complete copy of company data in `ssms.db`, any single mobile device can act as an emergency data recovery source if the cloud database is ever destroyed.
