# Android & Desktop Release Guide (Hostinger Standalone)

SSMS runs exclusively on Hostinger VPS (`https://api.am.veininfotech.com` backend, `https://am.veininfotech.com` frontend). Neither runtime operation nor releases depend on GitHub or Render.

## Building & Staging Android APK for Hostinger

1. Build the release APK pointing directly to Hostinger:
   ```powershell
   cd frontend
   flutter build apk --release --dart-define=API_URL=https://api.am.veininfotech.com
   ```
   Output: `frontend/build/app/outputs/flutter-apk/app-release.apk`

2. Upload the APK directly to Hostinger `/opt/ssms/releases/apk/SSMS_Account_Manager.apk` (no GitHub Releases required):
   ```powershell
   scp -i "$env:USERPROFILE\.ssh\id_ed25519_ssms" frontend\build\app\outputs\flutter-apk\app-release.apk root@189.72.151.174:/opt/ssms/releases/apk/SSMS_Account_Manager.apk
   ssh -i "$env:USERPROFILE\.ssh\id_ed25519_ssms" root@189.72.151.174 "chown ssms:ssms /opt/ssms/releases/apk/SSMS_Account_Manager.apk"
   ```
   Or include `-UploadApk` when staging a release bundle via `deploy_to_hostinger.ps1`.

3. Android devices upgrade directly via `GET https://api.am.veininfotech.com/app/download-apk` from in-app **Check for Updates**.

## Building Windows Desktop Release

```powershell
cd frontend
flutter build windows --release --dart-define=API_URL=https://api.am.veininfotech.com
```

## Notes
- Existing Android/Windows installations that previously saved a legacy Render URL in `SharedPreferences` automatically discard it on launch and switch to `https://api.am.veininfotech.com`.
- GitHub Actions workflows and Render fallbacks have been removed from production builds and update flows.
