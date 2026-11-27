# 📬 MailFlow — Smart Automated Email Scheduler

<p align="center">
  <img src="assets/Logo.png" width="120" alt="MailFlow Logo" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white"/>
  <img src="https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white"/>
  <img src="https://img.shields.io/badge/Gmail_API-EA4335?style=for-the-badge&logo=gmail&logoColor=white"/>
  <img src="https://img.shields.io/badge/Google_OAuth_2.0-4285F4?style=for-the-badge&logo=google&logoColor=white"/>
  <img src="https://img.shields.io/badge/License-MIT-brightgreen?style=for-the-badge"/>
</p>

<p align="center">
  <strong>MailFlow</strong> is a cross-platform automated email scheduler and bulk campaign manager built with Flutter. It combines Google OAuth 2.0 Gmail API delivery, PDF contact extraction, multi-day quota &amp; conflict resolution, reusable HTML templates, and an offline Simulation Mode for local testing across mobile, web, and desktop.
</p>

---

## ✨ Key Features

- **Automated Smart Dispatcher:** Schedules and dispatches emails sequentially with anti-spam configurable delays (0–5 min), stuck-job watchdog recovery, and Android exact-alarm wakeup (`android_alarm_manager_plus`).
- **Three Sending Modes (`Single`, `Multiple`, `PDF`):** Send one-off emails, multi-recipient lists, or extract hundreds of recipients directly from PDF documents (`syncfusion_flutter_pdf`).
- **Conflict Resolution Engine:** Automatically detects overlapping multi-day PDF schedules on the same sender account and lets you **Queue After** completion or **Merge PDFs** with proportional daily allocation.
- **Daily Quota Protection (50/day):** Tracks per-sender daily send limits with live progress gauges (`Email Limits`), automated midnight reset, and date-by-date quota breakdown (`Email Groups`).
- **Weekend Auto-Pause & Override:** Automatically pauses campaigns on weekends with an optional manual resume override.
- **Reusable HTML Templates & Auto-Formatter:** Save reusable subject and HTML body templates, load starter templates, or wrap plain text into HTML tags in one tap.
- **Contacts Directory & Searchable Dashboard:** Automatically archives extracted recipient emails into a searchable contacts directory, plus dashboard search and status filtering (`All`, `Scheduled`, `Running`, `Paused`, `Sent`, `Failed`).
- **Cross-Platform & Simulation Mode:** Runs on Android, Web, Windows, macOS, and Linux. Includes a built-in **Simulation / Test Mode** in Settings so you can test the entire scheduling and dispatch lifecycle locally without needing live Gmail OAuth credentials.

---

## 🏗️ Project Structure

```text
MailFlow-Flutter/
├── lib/
│   ├── config/
│   │   └── app_config.dart             # App constants, OAuth config, platform helpers
│   ├── models/
│   │   ├── scheduled_email.dart        # Campaign/schedule data model & status helpers
│   │   └── template_item.dart          # Subject & HTML body template model
│   ├── screens/
│   │   ├── splash_screen.dart          # Animated entry screen
│   │   ├── dashboard_screen.dart       # Main dashboard, filters, search, cards
│   │   ├── email_detail_screen.dart    # Email groups & multi-day quota planner
│   │   ├── email_limit_screen.dart     # Live per-sender daily quota monitor
│   │   └── settings_screen.dart        # Templates, sender accounts & Simulation Mode
│   ├── services/
│   │   ├── dispatcher.dart             # Background scheduler, watchdog & batch engine
│   │   ├── mail_service.dart           # RFC 2822 builder & Gmail REST API client
│   │   └── storage_service.dart        # SharedPreferences persistence layer
│   ├── theme/
│   │   └── app_theme.dart              # Clean White & Vivid Blue Material 3 theme
│   ├── utils/
│   │   ├── date_input_formatter.dart   # DD/MM/YYYY smart input formatter
│   │   ├── date_time_utils.dart        # Shared date/time & email validation helpers
│   │   ├── pdf_parser.dart             # Cross-platform PDF email extractor
│   │   └── time_input_formatter.dart   # 12-hour HH:MM input formatter
│   ├── widgets/
│   │   ├── email_dialogs.dart          # Contacts directory & schedule details dialogs
│   │   └── schedule_modal.dart         # Create/Edit/Resend modals & conflict picker
│   └── main.dart
├── test/
│   ├── models_and_utils_test.dart      # Unit tests for models, utils, storage & mail
│   └── widget_test.dart                # Widget & navigation smoke tests
├── android/                            # Android Gradle, Manifest & ProGuard config
├── web/                                # Flutter Web assets & manifest
├── ADDING_TEST_USERS.md                # Guide for Google Cloud OAuth test users
├── LICENSE                             # MIT License
└── pubspec.yaml
```

---

## 💻 Getting Started (Developers)

### Prerequisites

- **Flutter SDK** (`>= 3.24` / Dart `>= 3.5.0`)
- **Chrome / Edge** (for Web), **Android SDK** (for APK builds), or **Visual Studio C++** (for Windows desktop)

### Step 1 — Clone the Repository

```bash
git clone https://github.com/adityasingh300/MailFlow-Flutter.git
cd MailFlow-Flutter
```

### Step 2 — Fetch Dependencies

```bash
flutter pub get
```

### Step 3 — Run Tests & Static Analysis

```bash
flutter analyze
flutter test
```

### Step 4 — Run the Application

Run on your connected Android device, emulator, desktop, or Chrome:

```bash
# Run on Chrome (Web)
flutter run -d chrome

# Or run on Android / default connected device
flutter run
```

To supply your own Google OAuth 2.0 Client ID:

```bash
flutter run --dart-define=GOOGLE_CLIENT_ID=YOUR_CLIENT_ID.apps.googleusercontent.com
```

> **Quick Demo Without Google OAuth:** Open **Settings → Sending & Mode** inside the app and toggle **Simulation / Test Mode** on. You can schedule single, multi-recipient, and PDF campaigns immediately and watch the dispatcher process them locally.

### Step 5 — Build Release Artifacts

```bash
# Android APK
flutter build apk --release

# Web bundle
flutter build web --release
```

---

## 🔐 Google OAuth Setup Notes

If you connect your own Google Cloud project for live Gmail sending:
1. Enable the **Gmail API** in Google Cloud Console.
2. Configure the **OAuth consent screen** and add tester accounts (see [ADDING_TEST_USERS.md](ADDING_TEST_USERS.md)).
3. For Android, register your app package ID and SHA-1 certificate fingerprint; for Web, set `<meta name="google-signin-client_id" ...>` in `web/index.html` or pass `--dart-define=GOOGLE_CLIENT_ID=...`.

---

## 👨‍💻 Author

**Aditya Kumar**  
🐙 GitHub: [@adityasingh300](https://github.com/adityasingh300)

---

## 📄 License

This project is licensed under the **MIT License** — see the [LICENSE](LICENSE) file for details.

<p align="center">Made with ❤️ by Aditya Kumar</p>
