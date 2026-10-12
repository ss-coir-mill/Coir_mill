# Hostinger Deployment Report

## What has been prepared locally
1. **`docker-compose.prod.yml`**: A secure, isolated configuration deploying MySQL 8.0, FastAPI, and Nginx.
2. **`nginx/nginx.conf`**: Configured to route `am.veininfotech.com` traffic, enforcing HTTP -> HTTPS redirection and mapping the SSL certificates.
3. **`.env.prod.example`**: Secure template for managing the `DB_PASSWORD` and `JWT_SECRET`.

## What needs to be executed on the Hostinger VPS
I cannot execute the following commands because I do not have SSH access. You must provide SSH access, or run these commands yourself:

1. **Upload Files**: SCP or Git clone the `backend/`, `nginx/`, and `docker-compose.prod.yml` files to the VPS.
2. **Configure Secrets**: 
   ```bash
   cp .env.prod.example .env.prod
   nano .env.prod # Fill in strong passwords
   ```
3. **SSL Certificate (Certbot)**:
   ```bash
   sudo certbot certonly --standalone -d am.veininfotech.com
   ```
4. **Deploy**:
   ```bash
   docker compose -f docker-compose.prod.yml --env-file .env.prod up -d --build
   ```
5. **Run Alembic Migrations**:
   ```bash
   docker exec -it ssms_prod_fastapi bash -c "cd /app && alembic upgrade head"
   ```
6. **Seed Legacy Company**:
   ```bash
   docker exec -it ssms_prod_fastapi bash -c "python /app/seed_legacy.py"
   ```

## Missing Access / Blockers
- **Hostinger VPS SSH Keys / IP Address**
- **DNS Verification:** You must ensure `am.veininfotech.com` points to your VPS IP address in your DNS registrar before running Certbot.
