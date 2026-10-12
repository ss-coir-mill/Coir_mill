# Android Release Guide

## Flutter Build Status
The Flutter Android App Bundle (`.aab`) is currently being generated locally with the command `flutter build appbundle --release`.

## Configuration Changes
1. **Dynamic URL Routing**: Modified `sync_service.dart` to use `https://am.veininfotech.com` in Production Release builds, and `http://10.0.2.2:8000` in Debug builds.

## Google Play Console Submission Steps
1. Navigate to your Flutter project output directory: `build/app/outputs/bundle/release/app-release.aab`.
2. Ensure you have your `key.jks` Keystore configured in `android/key.properties`. (I have not touched this to preserve your private secrets).
3. Log into the Google Play Developer Console.
4. Create a new Release under the Production track.
5. Upload the `.aab` file.
6. Provide the required privacy policy URL, data safety form (indicating you collect financial data and user emails/phones), and screenshots.
7. Submit for review!
