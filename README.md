# DriveSync — Android ↔ Windows 3-Way Sync & Auto Sync via Google Drive

A cross-platform Flutter app for syncing a folder between your **Android phone (including GrapheneOS)** and **Windows computer** using a visible folder in **Google Drive**.

## Features

- **Smart 3-Way Sync + Offline Conflict Protection**:
  - Tracks a local sync baseline so edits and deletions on either device merge automatically in both directions.
  - Detects true offline conflicts (edited on both devices, or edited on one while deleted on the other) and protects your data by keeping both copies (`filename.conflict-<device>-<timestamp>.ext`) by default — or lets you choose *Newest Wins*, *Local Wins*, or *Drive Wins* in Settings.
  - Manual **Push to Drive** and **Pull from Drive** force-mirror buttons remain available whenever you want an explicit 1-way mirror.
- **Auto Sync**:
  - **Windows:** Live recursive folder watcher (5s debounce) + periodic Google Drive check.
  - **Android / GrapheneOS:** Background periodic sync via Android `WorkManager` (15/30/60 min, optional Wi-Fi-only) + automatic sync when opening/resuming DriveSync.
- **Unified Browser OAuth + Saved Refresh Token**:
  - Uses the **same Google Desktop OAuth Client ID & Secret** on both Windows and Android (loopback PKCE + encrypted refresh token).
  - **Zero Google Play Services or SHA-1 fingerprint dependency** on Android/GrapheneOS!
- **Native Android SAF Folder Access**:
  - Uses Android's native folder picker (`DocumentsContract` / Storage Access Framework) — no *"All files access"* permission or GrapheneOS Storage Scopes required.

---

## One-Time Google Cloud OAuth Setup

1. Open [Google Cloud Console](https://console.cloud.google.com/) and select or create a project.
2. Enable the **Google Drive API** (*APIs & Services → Library → Google Drive API → Enable*).
3. Configure **Google Auth Platform**:
   - **Audience:** External → click **Publish app** (switches to *In production*, preventing 7-day refresh token expiry and skipping Test User lists; no verification needed for personal use).
   - **Data Access:** Add scope `https://www.googleapis.com/auth/drive`.
4. Under **Clients → + Create client**, create **one Desktop app** OAuth client:
   - Copy the **Client ID** and **Client Secret**.
   - Paste the **exact same Client ID & Client Secret** into **DriveSync → ⚙️ Settings** on both your Windows PC and your Android phone!
   - When signing in via the browser, make sure to **check the Google Drive permission box** before clicking Continue.

---

## Building & Running

### Android APK
```bash
flutter build apk --release
```

### Windows Desktop EXE
```bash
flutter build windows --release
```

### Run Unit, Integration & Widget Tests
```bash
flutter test
```
