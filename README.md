# Illumina AVA PC Deployment Guide

Welcome, and thank you for helping your church bring **Illumina** to life. Illumina is the next generation of TJC Church Presenter, developed for True Jesus Church. To Church Presenter, thank you for more than 20 wonderful years of service. Illumina carries that story forward, embracing the latest web technologies to bring together services, media, streaming, recording, live interpretation, congregation engagement, and archives in one integrated operational hub. Built on a modern, flexible foundation, Illumina is also easier to maintain, update, and extend for the years ahead.

> 💡 *Illumina is built with Blazor and .NET, giving us a modern, web-based foundation that is easier to maintain, update, and extend. It runs on both Windows and Linux, and its browser-based interface works on iOS and Android devices too, so the whole congregation can follow along from any device.*

This guide will turn a standard Windows or Ubuntu PC into a dedicated, self-healing Illumina kiosk in just a few minutes. No IT background is needed. Ordinary setup questions offer a safe default; the important choice between a permanent church AVA PC and a test installation always requires an explicit answer. The installer then handles certificates, dependencies, displays, firewall settings, and the first launch.

---

## ✨ What awaits you

Step into a calmer, more confident way to serve. Illumina brings the familiarity of TJC Church Presenter together with thoughtful new workflows, so every volunteer can focus less on operating technology and more on serving people, leading worship, and sharing the Word.

* **Everything you already love, beautifully refreshed and connected.** Enjoy a more modern, polished, and consistent display design, alongside familiar workflows for preparing service details, navigating Bible passages, leading hymn singing and Holy Communion, and sharing Prayer and Announcement slides, all from one integrated platform.
* **Intelligent flow at your fingertips.** Purposeful **Next** buttons guide the operator or speaker naturally through verses, stanzas, and slides. Fewer searches and fewer awkward pauses mean a smoother, more confident service for everyone.
* **The congregation, included from every seat.** A quick scan of the live Congregation QR lets members follow along on their own phones—including reading the Bible in their chosen language. It is an especially warm welcome for members who appreciate a clearer, closer view.
* **Live interpretation, right in their earbuds.** An interpreter in another room hears the private pulpit mix and speaks into a phone headset; members simply tap a live language on `/view` and listen through their own earbuds. Custom languages and dialects—from Bahasa Indonesia to Hakka, Hokkien, Burmese, and Tamil—need no special receivers or separate media-server installation. Interpreters can reuse their private QR for every service, pair from Settings, or scan a secure one-use wall QR for the operator-configured duration. Clear mute, reconnect, listener-count, and handover controls keep the AVA operator confidently in charge.
* **A pulpit console that feels made for the moment.** Dedicated pulpit tablets start directly into a calm, full-screen experience for speakers and interpreters, with flowing navigation, annotations, and practical display and recovery controls. The technology quietly supports the message instead of competing for attention.
* **A welcome that feels personal.** Greet overseas members and friends with a beautiful Welcome poster that helps every guest feel seen, expected, and at home from the moment they arrive.
* **Your room, working together.** Coordinate Tapo smart plugs, the LED video wall, and PTZ cameras to automate everyday workflows, recall the right shot at the right time, and keep the church hall ready for worship.
* **Displays that follow the operator—and recover themselves.** Open the portal and your screens come to life in position; close it and the room settles quietly to rest. First-run display detection finds each monitor's role, and crashed windows relaunch automatically, often before anyone notices.
* **Broadcast-grade production without the complexity.** Stream to YouTube and Twitch with a scene-based production deck, PTZ control, and an overflow-hall feed, all from the same familiar interface.
* **Simple updates and real people to help.** *Menu → Check for Updates* keeps Illumina software, hymns, and Bible text current, while **Tell Illumina** gives you a direct way to report issues and share feedback with the team. You are never left to figure things out alone.

Whether this is your first time behind the AV desk or your hundredth service, Illumina gives you the confidence to create a welcoming, polished, and meaningful worship experience. Your next service is waiting—let's make it shine.

---

## 🔌 Hardware & Network Planning

Illumina is the central hub of your live production environment, coordinating displays, cameras, and smart infrastructure over the local network. A little planning up front makes setup effortless.

![Alt Architecture](./docs/architecture.png)

### Display Outputs
* **Left & Right Displays:** The congregation-facing main outputs. LED video walls, laser projectors, and large-format LCD panels are all first-class citizens.
* **CG Overlay:** A dedicated lower-third/chyron output, typically routed into a broadcast switcher or OBS via capture card. Optional — switch it on in **Menu → Settings → Displays** whenever your streaming hardware arrives.
* **Confidence Monitors:** Smaller windowed previews near the operator or pulpit for lyrics, slides, and stream health.
* **Aux Hall Display:** Full-resolution, low-latency Program video and audio for cry rooms, foyers, or secondary halls. NDI and ordinary cameras share the same pre-encode path; no second camera opening or monitor encode is needed. The installer supplies a version-pinned, SHA-256-verified Chrome for Testing runtime for the Broadcast Encoder/Aux profile so no shared-tab bar appears; normal Chrome remains the fallback and other kiosk windows are unchanged.

### Smart Control & Video Processing
* **Novastar Video Controllers:** Day/evening brightness schedules and LED cabinet health, straight from the portal — no more climbing into the rack.
* **Home Assistant & Tapo Switches:** Bring the LED walls and AV racks up or down from the portal, or as part of a service routine.

### Cameras & PTZ
* **Supported protocols:** VISCA, Pelco-D, and Pelco-P, over UDP (VISCA-over-IP) or serial (RS-232/RS-485).
* **NDI video sources:** In Broadcast's scene editor, choose **New Source → NDI Source → Detect**, or enter the exact source name/IP manually. Physical cameras have their own Detect picker. The official NDI runtime is bundled on Windows and Ubuntu—no NDI Tools installation or separate driver is required. Ubuntu setup includes Avahi for NDI discovery, PulseAudio/PipeWire audio enumeration, and V4L2 camera labels.
* **Placement:** keep PTZ cameras on the same local subnet as the AVA PC for low-latency preset recall and live tally.

### Network Requirements
* **Local subnet (port 80, HTTP):** congregation phones (QR overlay + `/view` page), pulpit tablets (`/tablet`), PTZ control, Novastar API, and Home Assistant — no internet required for any of them. Ethernet (RJ45) and Wi-Fi both work; the app prefers a connected Ethernet interface, falls back to Wi-Fi, and logs an error if neither supplies a usable private LAN address. The QR keeps following DHCP address changes, or Settings can pin an address explicitly. Members use the same Wi-Fi and, if their phone asks, allow Nearby Devices (Android) or Local Network access (iOS) for their browser.
* **Localhost only (port 443, HTTPS):** the operator portal is served securely on this PC alone.
* **Optional Live Interpretation:** interpreter phones use private-CA HTTPS on port **8443/TCP** and low-latency WebRTC media on **7881/TCP + 7882/UDP**. The bundled LiveKit management API stays on localhost. Only interpreter phones install the private certificate and allow microphone access; members listen on the ordinary `/view` page without certificate, microphone, or camera prompts. Floor audio follows the sermon-recording mixer input by default, with an optional different input for another-room interpreters.
* **Internet access:** Google Drive slide sync, YouTube/Twitch streaming, and one-tap updates.

---

## 🪟 Option A: Windows 10 / 11 Deployment

### Prerequisites
* A PC running Windows 10 or 11.
* An active internet connection (to fetch the app and its companions).
* Local Administrator privileges for this one-time setup.
* Your GitHub Read-Only Token (provided by your IT administrator).
* *Note: TCP ports 80 and 443 must be available. Setup detects IIS and common Windows port reservations and offers a guided repair before replacing application files.*

### Step 1: Open PowerShell as Administrator
1. Right-click the **Start Button** (Windows icon).
2. Select **Terminal (Admin)** or **Windows PowerShell (Admin)**.
3. Click **Yes** if prompted by User Account Control.

### Step 2: Run the Deployment Script
Copy the command below, right-click inside the PowerShell window to paste it, and press **Enter**:

```powershell
irm https://raw.githubusercontent.com/nickng70/Illumina-Installer/main/install-windows.ps1 -OutFile "$env:TEMP\install-windows.ps1"; Unblock-File "$env:TEMP\install-windows.ps1"; powershell -ExecutionPolicy Bypass -File "$env:TEMP\install-windows.ps1"
```

### Step 3: A Few Friendly Questions
The installer walks you through a short, self-explanatory setup:
* **Access Token:** Paste your GitHub token (kept hidden as you type).
* **How this computer will be used:** Explicitly choose **Church AVA PC** (creates the standard `avauser` Windows account with Illumina's transparent dove account picture, auto sign-in, and automatic portal launch) or **Try or test Illumina** (uses your current account; no new account and no auto sign-in by default). This is a Windows account choice—Illumina itself has no separate login. The dedicated account keeps everyday AV operation separate from administrator and personal files/browser sessions, reduces accidental system changes, and ensures automatic sign-in exposes only a standard AV workspace; the administrator account remains available for maintenance. For a new dedicated account, the installer requests a Windows-compatible password: at least 6 characters, any three of uppercase/lowercase letters, numbers, and symbols, without `avauser` or `ava`; it reprompts instead of aborting on a weak or mismatched entry.
* **Hardware & Language Survey:** Four quick questions — Right Display, Google Drive sync, and your primary + secondary display languages (English, Simplified/Traditional Chinese, Bahasa Indonesia, Bahasa Melayu). ENTER accepts the suggestion every time. Streaming/CG, smart plugs, and Novastar brightness aren't asked here: they're rarely wired up on install day, and **Menu → Settings** switches them on whenever you're ready.
* **Auto Sign-In for a current-account installation:** Off by default. *Security note: enabling it stores the account password in the machine registry, readable by administrators—the standard trade-off for a kiosk PC.*
* **Tips while you wait:** During the downloads, the installer shares rotating "Did you know?" tips — a mini-tour of what Illumina can do once your hardware arrives.

### Step 4: You're Live
A test/current-account installation starts Illumina, verifies the portal, and opens it automatically. A dedicated AVA PC installation offers a confirmed restart; Windows then signs into **AVA PC** and opens the portal automatically. Your administrator account remains available for maintenance. The **Illumina Portal** and **Restart Illumina** shortcuts are placed on the Public Desktop for both AVA and maintenance accounts; the Portal shortcut remains the everyday launcher if you ever close it.

---

## 🐧 Option B: Ubuntu Desktop Deployment

### Prerequisites
* A PC running Ubuntu Desktop (22.04, 24.04, or 26.04 LTS recommended).
* An active internet connection.
* The administrator (`sudo`) password for the PC.
* Your GitHub Read-Only Token (provided by your IT administrator).

### Step 1: Open the Terminal
Press **Ctrl + Alt + T**.

### Step 2: Run the Deployment Script
Copy the command below, paste it into the terminal, and press **Enter** (curl isn't preinstalled on a fresh Ubuntu, so the command installs it first):

```bash
sudo apt-get update && sudo apt-get install -y curl && curl -sSL https://raw.githubusercontent.com/nickng70/Illumina-Installer/main/install-ubuntu.sh -o /tmp/install-ubuntu.sh && sudo bash /tmp/install-ubuntu.sh
```

### Step 3: A Few Friendly Questions
* **Sudo Password:** Authorizes the installation. *When typing passwords in a Linux terminal, the screen stays completely blank (no asterisks) — that's normal POSIX security; just type and press Enter.*
* **Access Token:** Your GitHub read-only token.
* **How this computer will be used:** Explicitly choose **Church AVA PC** (dedicated `avauser`, auto sign-in, and automatic portal launch) or **Try or test Illumina** (current account, no new account, and no auto sign-in by default). Illumina itself has no separate login.
* **Hardware & Language Survey:** Right Display, Google Drive sync, and your primary + secondary display languages — that's all. Streaming, Home Assistant, and Novastar live in **Menu → Settings** for when your hardware arrives (plus the same rotating tips while the downloads run).

### Step 4: You're Live
A test/current-account installation opens the portal immediately after the launch check. A dedicated AVA PC installation offers a confirmed restart, then signs into **AVA PC** and opens the portal automatically. On Ubuntu 26.04 (or an earlier Ubuntu running GNOME/Wayland), one restart is required before opening the portal so GNOME Shell can load Illumina's native window-management helper. When upgrading from the earlier unsupported Wayland attempt, the installer also clears stale pseudo-screen window geometry once and keeps a backup beside the settings file; all display enable flags and unrelated settings are preserved.

Fresh Windows and Ubuntu installations share the same display defaults: the operator portal uses 75% of the primary monitor, Left confidence monitors are ready, and both CG and Broadcast start disabled. CG taskbar-hiding and its confidence monitor are pre-selected for its first enable; Broadcast's confidence monitor, Aux Hall, and encoder-hiding preferences are likewise staged for first use. The Right Display follows the installer survey. These values are written when neither an installed application nor saved `AppSettingsOverrides.json` exists; marker files left by older uninstallers do not suppress them. Update / repair and changing the installation type with real settings present preserve an existing machine's choices, and later parent toggles never force an operator's dependent choices back on. On the dedicated auto-login Ubuntu AVA account, the portal has an isolated Chrome profile and all Illumina Chrome profiles use Chrome's basic password store because GNOME cannot unlock its login keyring without a password prompt—do not save unrelated website passwords in those profiles. On the dedicated auto-login Ubuntu AVA account, the portal has an isolated Chrome profile and all Illumina Chrome profiles use Chrome's basic password store because GNOME cannot unlock its login keyring without a password prompt—do not save unrelated website passwords in those profiles.

Fresh Windows installations also download the release's content pack, so the published hymns, Bible text, and web-article corpus are ready immediately with the correct update baseline. Update / repair preserves each church's existing crawl and local content instead of replacing them.

> *Re-running the installer later (e.g. for a manual update)? Sign in as your administrator account first (e.g. `avaadmin`) — the dedicated `avauser` account intentionally has no sudo rights, so the installer's `sudo` steps will politely refuse.*

---

## 🧠 Presence-Driven Behavior (What Volunteers Will See)

Illumina is built around one simple, stress-free rule: **the displays follow the operator.**

* **Wake:** The moment the portal opens on the AVA PC itself, every configured display, confidence monitor, and (if enabled) the broadcast encoder wakes automatically and lands in its saved position.
* **Sleep:** When the last local portal tab closes, everything shuts down gracefully — any live broadcast is finalized first, so recordings and streams are never corrupted.
* **Self-heal:** If a display window crashes or is accidentally closed while an operator is present, the watchdog relaunches it within seconds. A dark wall fixes itself before anyone panics.
* **Remote-safe:** Portals opened from remote laptops or pulpit tablets never wake or sleep the walls — only the AVA PC's own portal controls the room. Two pulpit tablets (speaker + interpreter) can annotate and control at the same time.
* **Refresh-proof:** Browser refreshes and reconnects never lose operator input or live playback state.
* **Self-configuring displays:** On its very first launch, Illumina detects the monitors physically attached to the AVA PC and assigns each display role automatically (portal + confidence monitors on the operator screen, walls/CG/Aux Hall on the rest). If a screen lands on the wrong output, adjust it once in **Menu → Settings → Displays** — saved settings govern from then on.

---

## 🖥️ Daily Operation & Recovery

Once deployed, the PC is designed to be as stress-free as possible during live services.

### Powering On
On a dedicated AVA PC, simply press the power button. The system signs into **AVA PC**, starts the backend, and opens **Illumina Portal** automatically; the configured displays then wake on their own. On a current-account/test installation, sign in normally and click **Illumina Portal**.

### How Illumina Starts (for the curious)
There is no Windows Service or systemd unit. The backend starts through the AVA account's own login, so it always runs as the unprivileged kiosk user:

* **Windows:** the installer-provisioned `Illumina Backend` scheduled task runs at the chosen account's logon with limited interactive permissions. A dedicated installation also has an `Illumina Portal` logon task. These native tasks do not depend on a new account's profile or Startup folder having been initialized, and the same backend task provides the ordinary-user restart path after software updates.
* **Ubuntu:** `~/.config/autostart/illumina-backend.desktop` in the AVA account, launched by GDM3 after auto sign-in.

Both run the same `start-backend` script: stop any stale backend, start a fresh one hidden in the background, and verify the portal before reporting success. On Windows, the logon task and emergency Restart shortcut use the same administrator-owned `start-backend.ps1`; the task retries failed starts and validates its action, trigger, and limited interactive principal during installation. The Portal launcher gives normal cold starts a visible 45-second grace period and performs a final health check before offering recovery; initial waits, dialog display, retries, repairs, and outcomes are logged. The shared `startup-diagnostics.ps1` checks required TCP listeners and excluded port ranges. Setup checks before replacing application files, while the launchers explain conflicts and the Portal offers **Repair and retry** only for a verified stale Illumina backend. Third-party applications remain under the user's control. Supported Windows repairs—recreating only Illumina's firewall rule, removing an administrator-assigned port exclusion, restarting Windows NAT for a dynamic exclusion, or stopping IIS (`W3SVC`) and disabling its automatic startup when it is running behind the `System` HTTP listener—require a second review with explicit impact details and **Allow changes** consent, plus administrator elevation when needed. When supported and manual conflicts coexist, setup offers only the supported repairs and then checks again, leaving other applications under the user's control. The IIS repair leaves IIS installed, records its previous startup type in the restore instructions, and refuses to stop it when active dependent services need administrator review. Other `System` HTTP listeners remain manual so another Windows feature or application is never assumed to be IIS. Cancellation preserves church content and settings. `AppData/logs/backend-startup.log` records each Windows start, preflight, health-check result, Portal recovery attempt, and an FFmpeg launch check without stopping a healthy backend when FFmpeg fails. Illumina also writes a rolling daily application log to `AppData/logs/` inside the install folder (14 days kept). Windows setup writes redacted stage/warning/error logs to `C:\ProgramData\Illumina\logs\install-*.log` (10 latest kept), without recording token or password answers. The `/Error` page offers a prefilled **Tell Illumina** report and a localhost-only **Download diagnostics ZIP** button containing recent application/startup logs plus the latest installer and update logs when available.

### The Shortcuts

| Shortcut | Purpose | System Behavior |
| :--- | :--- | :--- |
| **Illumina Portal** | **Standard Launch** | Opens the operator portal, branded with the Illumina lampstand icon so it's unmistakable. Safe to click at any time, even during a live broadcast: a healthy portal opens immediately. On Windows, an unavailable portal opens the recovery helper; it restarts the backend only after the operator chooses **Repair and retry**. Pinned to the **taskbar** on Ubuntu (pinned automatically at first login); a **desktop** shortcut on Windows. |
| **Restart Illumina (only if frozen)** | **Emergency Recovery** | Force-closes the backend and kiosk display windows, then performs a clean launch. *Warning: this ends any active broadcast or recording — the cautionary name is deliberate, so volunteers never mistake it for the everyday launch.* |

### Support diagnostics and feedback

Tell Illumina attaches the same capped diagnostics ZIP offered by `/Error`. The Google Sheet should contain only report metadata, the support ID, and a file URL. To configure the receiver, open the feedback Sheet's **Extensions → Apps Script** and replace its code with `install/feedback-apps-script.gs`. In **Project Settings**, enable **Show `appsscript.json` manifest file**, then replace the manifest with `install/feedback-appsscript.json`; its explicit Sheets and Drive scopes avoid incomplete automatic authorization. Select **authorizeDiagnostics**, click **Run**, and grant both permissions as the support account. The helper creates and immediately trashes a tiny test file so Google must grant Drive write access, not merely folder/read access. Redeploy as that same account, available to anyone. To use **My Drive/Illumina/Logs**, open that folder and copy its ID from the Drive URL into `DIAGNOSTICS_FOLDER_ID`; files inherit the folder's sharing settings. Leave the ID empty to find/create **Illumina Support Diagnostics** instead. Set the Sheet columns to `SubmittedAtLocal`, `Category`, `Subject`, `Details`, `Name`, `Contact`, `PageUrl`, `AppVersion`, `UiLanguage`, `SupportId`, `DiagnosticsUrl`. The script also moves legacy log-tail submissions to Drive during the app/script rollout. The manifest's `USER_DEPLOYING` + `ANYONE_ANONYMOUS` settings run uploads as the authorized support account. When a new Apps Script deployment requires a new URL, update the shipped `Feedback:WebAppUrl`; startup replaces that exact retired Illumina URL in existing AppData overrides while preserving custom endpoints.

The diagnostics endpoint is available only to browsers on the AVA PC itself. It reads only known application, backend, installer, and update logs with per-file tail caps; settings, tokens, passwords, credentials, stream keys, uploaded content, and browser profiles are excluded. A local user can download the ZIP from `/Error` and email it when automatic submission is unavailable.

---

## 🔄 Updates That Feel Like Magic

**In the app:** open **Menu → Check for Updates**. New software installs with one tap (Illumina restarts itself); hymn, Bible, and article library updates apply with **no restart at all** — and anything a church edited locally is backed up before being replaced. The portal automatically retries its connection while the backend restarts.

**One-time Windows update repair:** installations created before the secure update helper was introduced need one final elevated installer run. Choose **Update / repair**; the installer keeps the church's settings and content while provisioning the protected update task and the ordinary AVA-account restart task. Subsequent software updates need no administrator password.

On Windows, the updater validates and stages the new release before Illumina closes, preserves the previous installation until the new backend answers, and automatically restores the previous version if the update fails. Its persistent log is `C:\ProgramData\Illumina\UpdateQueue\illumina-update.log`; include it with a support report if recovery instructions appear.

**From the command line (optional):** re-running the exact same command detects the existing installation and offers **Update / repair**, preserving its runtime account, sign-in behavior, hardware/language survey, settings, media libraries, slide decks, and recordings. Choose **Change the installation type** only when you intentionally want the full setup questionnaire again.

---

## 🛡️ Architecture & Security Posture

* **Principle of Least Privilege:** In kiosk mode the app runs under a strictly confined standard account, protecting the OS from accidental changes.
* **Automated Dependency Provisioning:** Chrome, LibreOffice, and FFmpeg are detected and installed automatically — no hunting for downloads. Windows also unblocks FFmpeg, grants the runtime account execute permission, and checks the binary during setup and every backend start.
* **Native Content Security:** Media assets and libraries are secured with native OS permissions (Windows ACLs / Linux POSIX), isolated from other user profiles.
* **Closed-Source Delivery:** Endpoints receive only compiled, production-ready binaries; source code never touches the AVA PC.
* **Automated Cryptography:** A private, machine-local HTTPS certificate is generated and trusted automatically on the AVA PC (including Chrome's own certificate store on Linux). Optional Live Interpretation adds a separate private CA whose public certificate is trusted once on interpreter phones only—no public domain is required.
* **Minimal Network Surface:** The operator portal stays on localhost; ordinary phones and tablets use LAN HTTP through Illumina's program-scoped firewall rule. Optional interpretation adds interpreter HTTPS and two media-transport rules, while LiveKit's management API remains loopback-only.

---

## 🧹 For IT Administrators: Full Uninstall

> **You almost never need this.** Re-running the installer is the correct recovery path for 99% of situations. This section is only for decommissioning a PC or repairing a fundamentally corrupted installation.

The uninstaller is a **clean-slate reset**, not a settings-preserving repair. It permanently removes the application, settings, media, slides, recordings, credentials, shortcuts, scheduled tasks, firewall rules, machine certificates (including Chrome's copy on Linux), Illumina-owned browser profiles, and other local state. Its only question asks whether to keep the GitHub token for convenient future installations; answering No removes that too. The next installation therefore receives fresh defaults. The dedicated `avauser` OS account and general-purpose companions (Chrome, LibreOffice, FFmpeg, Home Assistant) are left untouched.

**Windows:**
```powershell
irm https://raw.githubusercontent.com/nickng70/Illumina-Installer/main/uninstall-windows.ps1 -OutFile "$env:TEMP\uninstall-windows.ps1"; Unblock-File "$env:TEMP\uninstall-windows.ps1"; powershell -ExecutionPolicy Bypass -File "$env:TEMP\uninstall-windows.ps1"
```

**Ubuntu:**
```bash
sudo apt-get install -y curl && curl -sSL https://raw.githubusercontent.com/nickng70/Illumina-Installer/main/uninstall-ubuntu.sh -o /tmp/uninstall-ubuntu.sh && sudo bash /tmp/uninstall-ubuntu.sh
```

---

*Soli Deo Gloria — may Illumina serve your congregation well. If anything is unclear, the in-app **Menu → Tell Illumina** form reaches the team directly.*
