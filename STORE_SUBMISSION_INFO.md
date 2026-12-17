# Store Submission Info

Checked against the code on 2026-12-17. Items marked **TODO** need the owner's input.

## 1. Google Play: Create app

| Field | Value |
|---|---|
| App name (30 max) | `KY CHECKIN` |
| Package name (permanent) | `com.kneayerng.hrms` |
| Default language | English (United States) – en-US |
| App or game | App |
| Free or paid | Free (cannot become paid after publishing) |
| Declarations | Read and accept Developer Program Policies, US export laws, Play App Signing terms |

iOS bundle ID: `com.kneayerng.kycheck`. Version: 27.0.1, build 25. Min SDK 28, target SDK 36.

## 2. Store listing

**Short description (80 max)**

Staff attendance, leave, payslips, chat and daily HR tools for your company.

**Full description (4000 max)**

KY CHECKIN is the HR app for employees of companies that use the KY HR system. Record your attendance, request leave and keep up with work from your phone.

ATTENDANCE
• Check in and check out with location, Wi-Fi, QR code or NFC, as set by your company
• View your attendance history and summary

LEAVE AND PAY
• Request leave and follow its approval
• View your payslips
• Request a salary advance or staff loan from your employer, where enabled

TEAM AND COMMUNICATION
• Chat with colleagues, including photos, files and voice messages
• Read company notices, events and rules
• Share posts in the company feed
• Attend meetings with QR attendance

DAILY WORK
• Follow projects, tasks and training
• Submit daily work records and expense claims
• Share your live location during assigned deliveries and branch routes

LOCATION
Location confirms attendance at the workplace. If your company enables it, the app also uses location in the background for work-hours presence, active deliveries and branch routes. A notification is shown while tracking is active.

ACCOUNT REQUIRED
Your employer creates your account. You cannot sign up in the app. Available features depend on your company's settings and your role.

**Category:** Business. **Tags:** choose the closest HR/business tags offered.

**Contacts**
- Email: chhoeunreach@gmail.com (shown publicly)
- Website: **TODO** (`www.kneayerng.com` currently redirects to a `/lander` page)
- Phone: optional

**Graphics**
- Icon: 512 x 512 PNG, up to 1 MB. Resize `assets/icons/launcher_icon_ios.png` (1024 x 1024).
- Feature graphic: 1024 x 500 PNG/JPG, no transparency. **TODO**
- Phone screenshots: 2 to 8; use at least 4 at 1080 x 1920. **TODO**
  Suggested: home, check-in, attendance history, leave, payslip, chat. Use demo data only.

## 3. App content

| Section | Answer |
|---|---|
| Privacy policy | `https://hr.kytech.info/privacy` (default policy shown until HR writes one; needs backend deploy) |
| Ads | No ad SDK found. Answer No unless company banners promote third parties |
| App access | Restricted; provide the reviewer login below |
| Target audience | 18 and over |
| Content rating | Category: all other app types. Users interact: Yes. Users share content: Yes. Shares location: Yes. Purchases: No digital purchases |
| News app / Government app | No / No |
| Health | No health features |
| Financial features | Review carefully: the app has employer salary advances and staff loans. Describe them as internal employer benefits, not public lending |
| Advertising ID | Check the merged manifest of the final AAB for `AD_ID` before answering |

### Reviewer access

- Server URL: `https://demohr.rvstechsolution.com`
- Username / password: **TODO** (demo employee; no OTP, device approval or expiry)
- Server QR image link: **TODO** (a public link; the QR contains the server URL with `https://`)
- Instructions: Open the QR image link on another screen. Open the app, tap the verify button and scan the QR code, then sign in with the demo account. The demo account must be able to check in from outside the office.

### Data safety

Encrypted in transit: Yes, once all production media URLs are confirmed HTTPS.
Data deletion: users can ask their employer's HR or email the contact on the privacy policy. Accounts are created by the employer, not in the app.

| Data type | Collected | Purpose |
|---|---|---|
| Name, email, phone, user ID, employee profile | Yes | App functionality, account management |
| Salary, payslip, advance and loan data | Yes | App functionality |
| Precise and approximate location (incl. background) | Yes | App functionality |
| Photos and videos | Yes | App functionality |
| Voice messages | Yes | App functionality |
| Files and documents | Yes | App functionality |
| In-app messages, posts and comments | Yes | App functionality |
| Device IDs (device ID, FCM token) | Yes | App functionality, security |
| Crash logs / diagnostics | No Crashlytics dependency | Confirm with backend |

Sharing: Firebase and Pusher acting as service providers normally do not count as "sharing". Confirm no other third party receives data.

### Permission declarations

**Background location (video required)**
Core purpose: Employee location for work-hours presence, deliveries and branch routes.
Text: "When an employee starts an assigned delivery or branch route, or when the employer enables work-hours presence, KY CHECKIN records location so authorised managers can follow the trip or confirm presence. Tracking must continue while the employee uses another app or locks the screen. A persistent notification is displayed while tracking is active."

**Foreground service: location**
Use the text above. The video should show the start of a delivery, the disclosure, the permission prompt, the persistent notification and stopping.

**Photos and videos:** no declaration needed. Android now uses the system Photo Picker, and `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO` and `READ_MEDIA_VISUAL_USER_SELECTED` are removed from the manifest.

Other permissions: camera (QR and photos), microphone (voice messages), NFC (attendance tags), biometrics (confirm identity), notifications (HR alerts and chat).

## 4. Blockers before production

- [ ] **Signing check.** The app locks itself if its signing certificate is not trusted. Google re-signs Play installs. Either use the existing key as the Play app signing key, or copy the App signing SHA-256 from Play Console and build with both fingerprints (remove colons):
      `KY_TRUSTED_SIGNING_SHA256=<existing>,<play> ./scripts/build_android_store.sh`
      If the key changes, also add it to `assetlinks.json` on both link hosts and to Firebase.
- [x] **Privacy policy.** `/privacy` serves a default policy covering every row in Data safety until HR adds an `app-policy` page. Deploy the backend, then have it reviewed.
- [x] **Background location disclosure.** Added before the "Allow all the time" request for deliveries and branch routes (`lib/features/location/background_location_disclosure.dart`). Record it for the Play Console video.
- [x] **User content.** Posts can be reported and authors blocked (posts, comments and stories hidden; unblock under Blocked people). Chat can block too: open a one-to-one chat and tap the block icon. After that the person's new messages and chat notifications are hidden, you cannot message them, and their messages in group chats are hidden. Feed and chat share one block list. Run the `social_user_blocks` migration. HR/admin chat cannot be blocked, because it is the official channel.
- [ ] **Demo server.** Live on 2026-12-17, but Laravel Debugbar is public. Set `APP_DEBUG=false` and `DEBUGBAR_ENABLED=false`, then run `php artisan config:clear`.
- [x] **Store updates.** Play installs always update through Google Play and App Store installs through the App Store. Sideloaded APKs keep the server link.
- [ ] Reviewer account, graphics and videos.

## 5. Release

1. Run `./scripts/build_android_store.sh`.
2. Upload `build/app/outputs/bundle/release/app-release.aab` to Internal testing.
3. Install from Play, not from an APK, and test login, check-in, chat and notifications.
4. Personal developer accounts created after 13 Nov 2023 need a closed test with 12 testers for 14 continuous days before production.

**Release notes (en-US)**

First release on Google Play: attendance, leave, payslips, team chat and company updates.

## 6. Apple App Privacy checklist

Declare the same data categories used by the iOS app, including whether data is
linked to the user and whether it is used for app functionality, notifications,
analytics, or diagnostics.
