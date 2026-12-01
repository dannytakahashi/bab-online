# BAB Online Android — Google Play Release & Internal Testing Guide

Android's equivalent of Apple TestFlight is **Google Play Console → Testing → Internal testing**:
- **\$25 one-time** Google Play Developer account fee
- Up to **100 testers** by Gmail address
- **Zero review wait** (builds go live in ~2–5 minutes after upload and auto-update via Google Play)

## 1. Lock In Your Package ID (`applicationId`)
Once uploaded to Google Play, the package ID is permanent. Pass `-PappId=<your.id>` (or edit the default in `app/build.gradle.kts`).

## 2. Generate Your Upload Keystore (Once, Outside Git)
```bash
keytool -genkeypair -v -storetype PKCS12 \
  -keystore ~/bab-upload-key.jks \
  -alias bab-upload \
  -keyalg RSA -keysize 2048 -validity 10000
```
Create `androidClient/keystore.properties` (git-ignored):
```properties
storeFile=/absolute/path/to/bab-upload-key.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=bab-upload
keyPassword=YOUR_KEY_PASSWORD
```
*(Or in CI, export `BAB_UPLOAD_KEYSTORE`, `BAB_UPLOAD_STORE_PASSWORD`, `BAB_UPLOAD_KEY_ALIAS`, `BAB_UPLOAD_KEY_PASSWORD`.)*

## 3. Build the Signed Android App Bundle (`.aab`)
Built against **API 36 (`compileSdk = 36`, `targetSdk = 36`)** to meet Google Play's Android 16 target API requirement.

**Increment `-PversionCode` by 1 on every upload** (1, 2, 3, … — never reuse a number, even for internal testing of the same `versionName`, and never use a date). Without `-PversionCode`, `bundleRelease` (and a signed `assembleRelease`) fails before it builds anything.

```bash
./gradlew bundleRelease -PappId=com.babonline.android -PversionCode=2 -PversionName=1.0.0
```
Output: `app/build/outputs/bundle/release/app-release.aab`

**Archive every uploaded build:** Keep the exact uploaded `.aab` (which bundles the R8 mapping file needed to deobfuscate Play Console crash reports) and write down the git commit SHA for each `versionCode`. Without the `.aab` / mapping file for a release, crash stack traces from that `versionCode` cannot be read.

Upload the signed `.aab` to **Google Play Console → Testing → Internal testing → Create new release**, add your family members' Google emails to the tester list, and share the opt-in link.
