# DriveSync — Android ↔ Windows Push & Pull Folder Sync

A cross-platform Flutter app for manually syncing a folder between your **Android phone** and **Windows computer** using a visible folder in **Google Drive** as the sync area.

## How It Works

- **No auto-sync & no conflict resolution**: You stay in full control with explicit **Push** and **Pull** actions.
- **Mirror sync with diff preview**:
  - **Push (`Local → Drive`)** scans both sides by size + MD5 checksum, previews every file/folder to upload, overwrite, or delete, and mirrors your local folder to Google Drive after you confirm.
  - **Pull (`Drive → Local`)** previews every change and mirrors your Google Drive folder to your local folder using atomic writes so partial downloads never corrupt files.
- **Visible My Drive folder**: Pick or create any folder inside **My Drive** so you can always inspect your synced files in Google Drive.
- **Safe by default**: Push deletions move Drive files to **Google Drive Trash** (recoverable for 30 days), configurable in Settings.

---

## One-Time Google Cloud OAuth Setup

Because DriveSync talks directly to your Google Drive API (with no middleman server), create OAuth credentials in your own Google Cloud project:

1. Open [Google Cloud Console](https://console.cloud.google.com/) and create or select a project.
2. Enable the **Google Drive API** (*APIs & Services → Library → Google Drive API → Enable*).
3. Configure the **OAuth consent screen** (*Google Auth Platform → Branding / Audience*, or *APIs & Services → OAuth consent screen*):
   - Choose **External** (or **Internal** if using Google Workspace).
   - Under **Data Access / Scopes**, add `https://www.googleapis.com/auth/drive`.
   - Under **Audience**:
     - Either add your Google account under **Test users**, **or** click **Publish app** (switches from *Testing* to *In production*).
     - > **Tip:** Clicking **Publish app** avoids needing to list test users and prevents Google from expiring your Windows refresh token every 7 days. You do **not** need to submit for Google verification for personal use — on first sign-in just click **Advanced → Go to DriveSync (unsafe)** to approve your own app.
     - > **Troubleshooting `"Ineligible accounts not added"`:** Try your canonical Gmail address without dots (check *myaccount.google.com → Personal info*), or make sure the account is not enrolled in **Google Advanced Protection** or **Family Link / under-18 supervision**, or switch the app to **In production** via **Publish app**.
4. Create **two OAuth Client IDs** under *APIs & Services → Credentials → Create Credentials → OAuth client ID*:

### A. For Windows (Desktop OAuth Client)
- Application type: **Desktop app**
- Copy the **Client ID** and **Client Secret**.
- Paste them into **DriveSync → Settings → Google OAuth Credentials** (or bake them at build time with `--dart-define`):
  ```bash
  flutter build windows --release \
    --dart-define=GOOGLE_DESKTOP_CLIENT_ID=YOUR_CLIENT_ID \
    --dart-define=GOOGLE_DESKTOP_CLIENT_SECRET=YOUR_CLIENT_SECRET
  ```

### B. For Android (Android OAuth Client)
- Application type: **Android**
- Package name: `com.drivesync.drive_sync`
- SHA-1 signing certificate fingerprint:
  ```bash
  cd android && ./gradlew signingReport
  ```
  (Copy the SHA-1 from the `debug` or your release keystore.)
- *(Optional)* If your Android device's Credential Manager asks for a server client ID, also create a **Web application** OAuth Client ID in the same project and enter it under **Settings → Android Web Server Client ID** (or `--dart-define=GOOGLE_ANDROID_SERVER_CLIENT_ID=...`).

---

## Building & Running

### Android APK
```bash
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
```
> On Android 11+, grant **All files access** when prompted so DriveSync can read and mirror any folder on internal storage.

### Windows Desktop EXE (run on Windows or via GitHub Actions)
```bash
flutter build windows --release
# Output: build/windows/x64/runner/Release/drive_sync.exe
```

### Run Unit & Widget Tests
```bash
flutter test
```
