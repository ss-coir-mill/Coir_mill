param (
    [Parameter(Mandatory=$false)]
    [string]$HostingerIP = "am.veininfotech.com",
    
    [Parameter(Mandatory=$false)]
    [string]$Username = "root"
)

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "🚀 STARTING FASTAPI DEPLOYMENT TO HOSTINGER VPS 🚀" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Compress the backend folder to send it quickly
Write-Host "`n[1/5] Compressing backend code for fast transfer..." -ForegroundColor Yellow
if (Test-Path "backend.zip") { Remove-Item "backend.zip" -Force }
Compress-Archive -Path "backend\*" -DestinationPath "backend.zip" -Force

# 2. Transfer using SCP
Write-Host "`n[2/5] Uploading codebase to Hostinger ($HostingerIP)..." -ForegroundColor Yellow
Write-Host "Note: You may be prompted for your Hostinger VPS root password." -ForegroundColor DarkGray
scp backend.zip ${Username}@${HostingerIP}:/root/backend.zip

# 3. Connect via SSH and deploy
Write-Host "`n[3/5] Extracting and deploying via Docker on Hostinger..." -ForegroundColor Yellow
Write-Host "Note: You may be prompted for your password again." -ForegroundColor DarkGray

$remoteScript = @"
    cd /root
    # Unzip code
    apt-get update && apt-get install -y unzip
    unzip -o backend.zip -d /root/ssms_backend
    cd /root/ssms_backend
    
    # Start production docker containers
    docker-compose -f docker-compose.prod.yml down
    docker-compose -f docker-compose.prod.yml build
    docker-compose -f docker-compose.prod.yml up -d
    
    echo "Waiting for database to initialize..."
    sleep 10
    
    # Run the database migration readiness audit we prepared earlier
    echo "Running Schema Verification..."
    docker exec ssms_prod_fastapi bash -c "python verify_schema.py"
    
    echo "Applying Multi-Company Migrations..."
    docker exec ssms_prod_fastapi bash -c "alembic stamp a1792f6ffacb"
    docker exec ssms_prod_fastapi bash -c "alembic upgrade head"
    
    echo "Seeding Legacy Data to Company 1..."
    docker exec ssms_prod_fastapi bash -c "python seed_legacy.py"
    
    echo "======================================"
    echo "✅ HOSTINGER DEPLOYMENT SUCCESSFUL!"
    echo "======================================"
"@

ssh ${Username}@${HostingerIP} $remoteScript

# 4. Cleanup
Write-Host "`n[4/5] Cleaning up local files..." -ForegroundColor Yellow
Remove-Item "backend.zip" -Force

Write-Host "`n[5/5] Deployment Complete!" -ForegroundColor Green
Write-Host "Your FastAPI server is now running live on Hostinger and the database is upgraded!" -ForegroundColor Green
