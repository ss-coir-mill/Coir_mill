# Android Release Guide

## Latest APK Build Status
The release APK has been compiled and updated:
- **Root binary**: `SSMS_Account_Manager_v1.apk` (60.9 MB)
- **Build output**: `frontend/build/app/outputs/flutter-apk/app-release.apk`
- **Version**: `1.0.4+5` (configured for clean in-place upgrade on Android)
- **Default backend URL**: `https://coir-mill.onrender.com`
- **Network Permissions**: `android.permission.INTERNET` and `android.permission.ACCESS_NETWORK_STATE` enabled in production manifest.

### Key Changes in v1.0.4:
- **Consolidated Single Asset Management Section**: Removed separate "Vehicle Management" and "Factory Management" dashboard tiles in favor of a single, unified "Asset Management" section and entry point.
- **Unified Assets Tab**: Integrated Vehicles and Factory Machinery into a single "Assets" tab with clean segmented switching (`[ Vehicles | Factory Machinery ]`).
- **Two-Way Daily Ledger Integration**: Maintenance records in both Vehicles and Factory Machinery integrate directly into Daily Ledger (`paid_amount`, `unpaid_amount`, `payment_account`, `payment_account_type`). Deletions and updates synchronize automatically.
- **Machinery Running Hours Tracking**: Operating hours meter logging with strict decrease-prevention validation to ensure audit integrity.
- **Fleet Statutory Compliance Alert System**: Real-time status cards and countdown badges for Insurance, Fitness Certificate (FC), and Pollution Under Control (PUC) expiries with color-coded alerts (Overdue, Due in < 30 days, Valid).
- **PDF Maintenance Work Order & Service Report Generator**: Formatted professional work orders and maintenance invoices with company header, spare parts breakdown, labour costs, and signature lines. Direct printing and PDF sharing support via `printing` package.
- **Financial Expenditure Analytics**: Real-time fleet vs factory expenditure ratio progress bars and 1-tap ledger navigation for complete audit reconciliation.

## Publishing to GitHub Releases

### Option 1: Automatic Release via Git Tag (GitHub Actions)
A GitHub Actions workflow is configured in [`.github/workflows/release.yml`](.github/workflows/release.yml). Whenever you push a release tag, GitHub will automatically compile the APK and attach `SSMS_Account_Manager.apk` to a new GitHub Release:
```bash
git add .
git commit -m "Release v1.0.4: Unified Asset Management single section"
git tag v1.0.4
git push origin main
git push origin v1.0.4
```

### Option 2: Manual Upload on GitHub Web
1. Open your GitHub repository: [https://github.com/SREE-KAVIN/Coir_mill/releases/new](https://github.com/SREE-KAVIN/Coir_mill/releases/new)
2. Enter a tag version (e.g. `v1.0.1`).
3. Drag and drop `SSMS_Account_Manager_v1.apk` into the release binary attachment box.
4. Click **Publish release**.

## Google Play Console Submission Steps
1. Navigate to your Flutter project output directory: `frontend/build/app/outputs/bundle/release/app-release.aab`.
2. Ensure you have your `key.jks` Keystore configured in `android/key.properties`.
3. Log into the Google Play Developer Console.
4. Create a new Release under the Production track.
5. Upload the `.aab` file.
6. Submit for review!

