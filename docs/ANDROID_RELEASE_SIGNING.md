# Android release signing

JUMAA must never distribute an APK or AAB signed with the Android debug key.

## One-time upload key creation

Run locally from the repository root. Keep the keystore private and do not upload it to GitHub.

```bash
keytool -genkeypair -v \
  -keystore android/app/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias jumaa-upload
```

Use a strong unique keystore password and key password. Store them in a password manager. Keep at least two secure, encrypted backups of the keystore. Loss of the upload key can delay app updates; never send the keystore or passwords in chat.

## Local Gradle configuration

Create `android/key.properties` locally (this file is ignored by Git):

```properties
storeFile=upload-keystore.jks
storePassword=REPLACE_WITH_YOUR_KEYSTORE_PASSWORD
keyAlias=jumaa-upload
keyPassword=REPLACE_WITH_YOUR_KEY_PASSWORD
```

The `storeFile` path is resolved from the Android app module directory, so the example points to `android/app/upload-keystore.jks`.

The Android Gradle release build now requires all four properties. Debug builds do not require the release key. Do not restore a debug-signing fallback for release builds.

## Verify the key and certificate

```bash
keytool -list -v -keystore android/app/upload-keystore.jks -alias jumaa-upload
```

Register the upload certificate SHA-1 and SHA-256 fingerprints with Firebase if a Firebase product requires them. Keep the same upload key for future uploads unless a deliberate Play App Signing key-reset process is followed.

## Release artifact checks

After the private key is configured and the project has passed its tests:

```bash
flutter build appbundle --release
flutter build apk --release
` ``

Verify the generated AAB/APK signatures with Android SDK Build Tools `apksigner` / `jarsigner` and confirm the application ID is `co.jumaa.app`. Test the signed build on a physical Android device before Play Console submission.

## Git safety

The repository ignores `android/key.properties`, `*.jks`, and `*.keystore`. Confirm with `git check-ignore` before creating or copying any signing files. Never commit credentials, keystores, or private signing material.
