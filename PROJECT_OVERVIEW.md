# HealthHome Project Overview

**Audit snapshot:** 15 November 2026  
**Workspace:** `C:\Users\hp\HEALTH_HOME`

This file describes the project as it appears in the local source checkout. It documents configured services and repositories; it does not certify that external dashboards, credentials, or live deployments are currently active.

## 1. What HealthHome is

HealthHome is a healthcare services application with separate experiences for patients, doctors, laboratories, pharmacies, and administrators. The mobile client is written in Flutter/Dart. It uses an HTTPS REST API written in Node.js and Express. MongoDB stores the application records.

## 2. Architecture

```mermaid
flowchart LR
    App[Flutter Android app]
    API[Node.js / Express API on Render]
    DB[(MongoDB Atlas)]
    Files[Cloudinary file storage]
    Pay[Razorpay payments]
    Calls[Agora video calls]
    Push[Firebase Cloud Messaging]

    App <-->|HTTPS REST / JSON| API
    API <--> DB
    App --> Files
    API --> Files
    App <--> Pay
    API <--> Pay
    App <--> Calls
    API --> Calls
    API --> Push
    App <--> Push
```

The app's default API endpoint is `https://healthhome-in-g4xh.onrender.com`. The Flutter build can override it with `HEALTHHOME_API_BASE_URL`. See [the Flutter API service](https://github.com/sanvi273/HEALTHHOME/blob/lab-reschedule-feature/lib/services/api_service.dart).

## 3. Application areas

- **Patient:** account and profile, doctor search and appointments, video consultations, laboratory test bookings and reports, prescription uploads, medicine orders, payments, and order tracking.
- **Doctor:** professional profile and verification, appointment management, patient reports, rescheduling, and video consultations.
- **Laboratory:** professional verification, test catalogue, bookings, sample collection, rescheduling, and report uploads.
- **Pharmacy:** professional verification, medicine catalogue, prescription orders, payment details, and delivery workflow.
- **Admin:** professional verification review and application administration. Admin and service APIs are part of the backend.

The backend route groups include authentication, terms, verification, doctors, laboratories, pharmacies, appointments, video calls, addresses, profiles, medicines, carts, orders, lab orders, sample collectors, prescriptions, payments, and admin functions.

## 4. Source repositories and current Git layout

| Code | Local directory | GitHub repository | Checked-out branch |
|---|---|---|---|
| Flutter app | `frontend/` | [sanvi273/HEALTHHOME](https://github.com/sanvi273/HEALTHHOME) | `lab-reschedule-feature` |
| Node/Express API | `backend/` | [sanvi273/healthhome.in](https://github.com/sanvi273/healthhome.in) | `main` |

The workspace root also points to `sanvi273/HEALTHHOME` on branch `main`. Its Git tree records `frontend` and `backend` as Git links, but the root checkout has no `.gitmodules` file. At this audit, the child repositories are clean and synced with their remotes, while the root checkout shows modified child pointers. Treat the `frontend/` and `backend/` repositories as the source of truth and run Git commands from those folders. A fresh clone of the root alone will not automatically initialize the child repositories.

## 5. Platforms and integrations

| Platform or package | Project use | Notes |
|---|---|---|
| Flutter / Dart | Android app UI and client logic | App version in [pubspec.yaml](https://github.com/sanvi273/HEALTHHOME/blob/lab-reschedule-feature/pubspec.yaml) is `1.0.0+1`. |
| Node.js / Express | REST API | Starts with `npm start` (`node server.js`). |
| MongoDB Atlas / Mongoose | Persistent accounts, profiles, bookings, orders, reports, and verification records | Connection comes from the backend `MONGO_URL` environment variable. |
| Render | Backend hosting target | The API URL and project setup notes point to Render. The Render dashboard and live service health were not inspected. |
| Cloudinary | Images and documents | Used by client uploads and backend verification/document flows. |
| Razorpay | Online payment processing | Server-side credentials are used for creating and verifying payments. The app also implements separate cash-on-delivery flows. |
| Agora | Video-call media and credentials | The backend issues short-lived Agora tokens for call participants. |
| Firebase / FCM | Incoming-call push notifications | Firebase project ID: `healthhome-c6346`. The backend call-push setup expects a Firebase service account in its runtime environment. |
| OneSignal | Push subscription registration | The app initializes OneSignal and sends its subscription ID to the backend. FCM is the documented delivery path for incoming-call notifications. |
| Geolocator and geocoding | Device location and address lookup | Used in location/address flows. The Google Maps Flutter package is installed, but this source scan did not find an active `GoogleMap` widget. |
| Google Play Console | Intended Android app distribution | The project source does not establish that a production release is published. A prior console screenshot showed developer verification still pending; check the current console before release. |

Firebase Auth, Firestore, and Storage packages are dependencies, but the current Dart source scan did not find active use of them for core account, database, or file-storage flows. The app's main data path is the REST API and MongoDB; uploaded files use Cloudinary. Firebase project settings are in [firebase_options.dart](https://github.com/sanvi273/HEALTHHOME/blob/lab-reschedule-feature/lib/firebase_options.dart).

## 6. File and OTP workflows

- **Lab reports:** the current lab report upload accepts JPG, JPEG, and PNG photos. The backend rejects PDF report entries. This is separate from professional verification documents.
- **Professional verification:** accepts PDF, JPG, JPEG, and PNG documents up to 10 MB. License number, organization, and registration details are stored with the uploaded application.
- **Authentication:** sign-in uses a phone number and password through `/api/auth/login`. Registration creates the account directly after the user accepts the current role terms.
- **Lab collection OTP:** generated and verified by the backend. The OTP is stored encrypted for patient retrieval and a hash is used for verification.
- **Call notifications:** the doctor starts an eligible call through the API; Firebase Cloud Messaging notifies the patient's registered device. Agora supplies the call media and short-lived participant tokens.

## 7. Local development

### Backend

Run in PowerShell:

```powershell
cd C:\Users\hp\HEALTH_HOME\backend
npm install
npm run dev
```

`npm start` runs `node server.js`. The backend reads its configuration from environment variables. Do not commit a populated `.env` file.

### Flutter app

Run in a second PowerShell window:

```powershell
cd C:\Users\hp\HEALTH_HOME\frontend
flutter pub get
flutter run
```

By default, this build sends API requests to the Render URL above. To use a locally running backend from a physical Android phone, set `HEALTHHOME_API_BASE_URL` to the development computer's LAN IP and backend port. `localhost` on the phone means the phone itself, not the computer.

For an Android release bundle, configure release signing and build with:

```powershell
flutter build appbundle --release
```

Each Play release needs an increased Flutter build number in `pubspec.yaml`. Google Play then distributes the new app version; pushing source code to GitHub alone does not update installed apps.

## 8. Runtime configuration

Names below describe configuration keys only; no credential values belong in this document, Flutter source, or Git history.

### Backend runtime

- `PORT`
- `MONGO_URL`
- `JWT_SECRET`
- `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`
- `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET`
- `AGORA_APP_ID`, `AGORA_APP_CERTIFICATE`
- `FIREBASE_SERVICE_ACCOUNT_JSON` for the documented FCM service-account path
- `ADMIN_PHONE`, `ADMIN_EMAIL`, `ADMIN_PASSWORD` if used by the admin bootstrap flow

### Flutter build defines

- `HEALTHHOME_API_BASE_URL` to override the default API host

Never pass database credentials, payment secrets, Cloudinary API secret, Agora certificate, Firebase service-account private key, or admin password to Flutter.

## 9. Deployment responsibilities

- **Backend:** deploy the `backend/` service to Render with `npm start`, set runtime secrets in Render's environment settings, and connect it to MongoDB Atlas.
- **Mobile app:** build a signed Android App Bundle and distribute through a Play Console testing or production track. The local debug APK is for development, not final distribution.
- **Files:** configure Cloudinary credentials/presets for the expected upload types and access patterns.
- **Notifications/video:** configure Firebase Admin credentials and Agora server credentials in the backend runtime as appropriate.

Backend releases can be deployed without reinstalling the app when API compatibility is maintained. Flutter UI or client-code changes require a new Android release for users to receive them.

## 10. Security and project health notes

1. **Credential history needs remediation.** The current backend `.env` is ignored and absent from the current commit, but Git history contains commits that touched `.env`, reachable from `origin/main`. Treat any real credentials in those historical versions as exposed: rotate them in the respective provider dashboards, then remove the file from Git history. Rotate first; history cleanup alone does not revoke a credential. Rotating `JWT_SECRET` signs users out and also makes existing encrypted lab collection OTPs unrecoverable, so active OTPs must be regenerated.
2. **Keep secrets server-side.** Use Render environment variables for production secrets and a local ignored `.env` for development. Commit only a sanitized `.env.example` if a sample is needed.
3. **OTP setup notes are out of sync with source.** `OTP_SETUP.md` says registration does not send an OTP and describes password recovery, while the current auth routes/controller implement registration OTP and do not expose password recovery. Follow the current source when changing this flow and update the setup notes separately.
4. **Git layout should be clarified.** The root repo has child Git links but no `.gitmodules`, and its child pointers currently differ from the child repository heads. If the root is intended to be the one-click project clone, add proper submodule metadata or convert the layout into a normal monorepo.
5. **Testing is not full production certification.** `QA_AUDIT.md` records targeted checks and explicitly notes that every role workflow, live payment/database integrations, and physical-device workflows were not all exercised. It also records a broader Flutter analyzer backlog.
6. **Incoming-call platform limits:** the call setup notes describe Android FCM/full-screen notifications. The repository does not include native iOS PushKit/CallKit integration, so iOS does not have a guaranteed native incoming-call screen while backgrounded or terminated.

## 11. Project references

- [Backend package and scripts](https://github.com/sanvi273/healthhome.in/blob/main/package.json)
- [Backend server and route mounts](https://github.com/sanvi273/healthhome.in/blob/main/server.js)
- [Flutter dependencies and version](https://github.com/sanvi273/HEALTHHOME/blob/lab-reschedule-feature/pubspec.yaml)
- [Flutter API base URL](https://github.com/sanvi273/HEALTHHOME/blob/lab-reschedule-feature/lib/services/api_service.dart)
- [OTP setup notes](OTP_SETUP.md)
- [Video-call setup notes](VIDEO_CALL_SETUP.md)
- [Prior QA audit and limits](QA_AUDIT.md)

