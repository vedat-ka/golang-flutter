# Go + Flutter Fullstack App Login, Anmeldung, Dashboard (BFF-Pattern, Web, Android & Docker, Websocket)

Vollständige Fullstack-Anwendung Login, Anmeldung, Dashboard nach dem **BFF-Pattern (Backend for Frontend)** mit **Golang Core-Backend**, **Web-BFF (`HttpOnly` Session-Cookies)**, **Mobile-BFF (Bearer-Token für Android)**, **PostgreSQL 16** und einem **Flutter Frontend** für **Web** und **Android**, komplett containerisiert mit **Docker**.

---

## Architektur (BFF-Pattern)

```text
Flutter Web (Browser) ──► Nginx (:3000) ──► Web-BFF (Go :8081)    ──┐
  (HttpOnly Cookie,         /api/*            Cookie ↔ JWT in DB     │
   kein JWT im Browser!)                                             ├──► Core-Backend (Go :8080, intern) ──► PostgreSQL 16 (:5432)
                                                                     │      - users (Profil + Avatar)
Flutter Android App ──────────────────────► Mobile-BFF (Go :8082) ──┘      - user_sessions (JWT-Hashes)
  (Bearer Token)                              Schlanke Mobile-API          - web_bff_sessions (Cookie-IDs)
```

### Dienste & Ordner
- **`backend/`** – Internes **Golang Core-Backend** (`:8080`, nicht direkt nach außen exponiert): Authentifizierung (`bcrypt`, JWT, `user_sessions`), Benutzerprofil & Profilbild, Dashboard-Daten.
- **`bff/web/`** – **Web-BFF** (`:8081`, über Nginx unter `/api/` erreichbar):
  - Speichert das Core-JWT serverseitig in PostgreSQL (`web_bff_sessions`) und sendet dem Browser **nur ein `HttpOnly`, `SameSite=Lax` Session-Cookie** (`goflutter_sid`).
  - Entfernt das `token`-Feld aus Login-/Registrierungsantworten – JavaScript und `localStorage` im Browser sehen niemals ein JWT.
- **`bff/mobile/`** – **Mobile-BFF** (`:8082`):
  - Direkter Einstiegspunkt für die Flutter-Android-App mit Bearer-Token und kompaktem Mobile-Dashboard-Feed.
- **`frontend/`** – **Flutter App** (Material 3, Web & Android):
  - Login- & Registrierungsansicht mit Validierung und Demo-Button.
  - Geschützter Router (`MaterialApp.router` mit History-Ersetzung): Nach der Anmeldung führt **Browser-Zurück** niemals zurück zur Login-Ansicht.
  - Responsive Seitennavigation (einklappbare Sidebar im Web ≥ 900 px, `NavigationDrawer` auf Android).
  - Ansichten: **Übersicht**, **Projekte**, **Benutzerdaten** (Profilbild-Upload für Web & Android + vollständiges Datenformular), **Einstellungen** (Hell/Dunkel/System + BFF-Status) & **Abmelden**.

---

## `HttpOnly` Session-Cookie ohne HTTPS?

- **Ja, `HttpOnly` funktioniert auch ohne HTTPS** (z. B. lokal über `http://localhost:3000`).
- Wichtig ist die Unterscheidung der Cookie-Flags:
  - **`HttpOnly`** → verhindert, dass JavaScript (`document.cookie`) das Cookie ausliest. Funktioniert sowohl mit `http://` als auch `https://`.
  - **`SameSite=Lax`** → schützt vor CSRF und funktioniert über `http://` und `https://`, solange Frontend und Web-BFF über dieselbe Origin laufen (hier per Nginx auf `http://localhost:3000/api/`).
  - **`Secure`** → erlaubt den Versand nur über `https://` (über eine lokale LAN-IP mit `http://` würde der Browser das Cookie sonst ablehnen).
- Deshalb ist das `Secure`-Flag über `COOKIE_SECURE` konfigurierbar (siehe [.env.example](.env.example)):
  - **Lokal (HTTP)**: `COOKIE_SECURE=false` (Standard)
  - **Produktion (HTTPS/TLS)**: `COOKIE_SECURE=true` setzen!

---

## Schnellstart mit Docker

```bash
docker compose up --build -d
```

Danach öffnen:
- **Flutter Web App (via Nginx + Web-BFF)**: http://localhost:3000
- **Web-BFF Healthcheck**: http://localhost:3000/api/health (oder http://localhost:8081/api/health)
- **Mobile-BFF Healthcheck (Android)**: http://localhost:8082/api/health
- **PostgreSQL**: `localhost:5432` (`appuser` / `apppassword` / DB `appdb`)

### Demo-Zugangsdaten
Beim ersten Start wird automatisch ein Demo-Konto in PostgreSQL angelegt:
- **E-Mail**: `demo@example.com`
- **Passwort**: `Demo1234!`

---

## Android starten oder APK mit Docker bauen

Stelle sicher, dass der Docker-Stack läuft (`docker compose up -d postgres backend mobile-bff`). Die Android-App spricht standardmäßig das **Mobile-BFF auf Port `8082`** an.

### Option 1: Android APK direkt per Docker bauen (ohne lokales Flutter/Android SDK)

Für den **Android Emulator** (`10.0.2.2` zeigt auf den Host-PC):
```bash
docker build -f frontend/Dockerfile.android --build-arg API_BASE_URL=http://10.0.2.2:8082/api --output type=local,dest=./dist frontend
```

Für ein **echtes Android-Smartphone im gleichen WLAN** (ersetze `192.168.1.50` mit der IP deines PCs):
```bash
docker build -f frontend/Dockerfile.android --build-arg API_BASE_URL=http://192.168.1.50:8082/api --output type=local,dest=./dist frontend
```

Die fertige APK liegt anschließend unter `./dist/app-release.apk`.

### Option 2: Direkt mit lokalem Flutter SDK ausführen

```bash
cd frontend
flutter pub get

# Android Emulator (Standard-URL: http://10.0.2.2:8082/api)
flutter run

# Echtes Android-Gerät im LAN
flutter run --dart-define=API_BASE_URL=http://<DEINE-PC-IP>:8082/api

# Lokal im Browser (gegen Web-BFF auf :8081)
flutter run -d chrome
```

---

## BFF-Endpunkte

| Methode | Pfad (Web-BFF `:3000/api` & Mobile-BFF `:8082/api`) | Auth Web-BFF | Auth Mobile-BFF | Beschreibung |
| :--- | :--- | :--- | :--- | :--- |
| `GET` | `/api/health` | Öffentlich | Öffentlich | Prüft BFF, Core-Backend & PostgreSQL |
| `POST` | `/api/auth/register` | Öffentlich | Öffentlich | Registriert Nutzer in PostgreSQL (Web setzt `HttpOnly`-Cookie, Mobile liefert JWT) |
| `POST` | `/api/auth/login` | Öffentlich | Öffentlich | Prüft Login gegen PostgreSQL (`bcrypt`) & startet Sitzung |
| `POST` | `/api/auth/logout` | `HttpOnly` Cookie | `Bearer <JWT>` | Widerruft Sitzung in PostgreSQL & löscht Web-Cookie |
| `GET` | `/api/auth/me` | `HttpOnly` Cookie | `Bearer <JWT>` | Aktuelles Benutzerprofil (inkl. Profilbild & `last_login_at`) |
| `PUT` | `/api/auth/me` | `HttpOnly` Cookie | `Bearer <JWT>` | Speichert Profilbild & Benutzerdaten in PostgreSQL |
| `GET` | `/api/dashboard` | `HttpOnly` Cookie | `Bearer <JWT>` | Client-spezifisches Dashboard (Live-Werte aus PostgreSQL) |
