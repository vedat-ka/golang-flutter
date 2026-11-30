# Go + Flutter Fullstack App Login, Anmeldung, Dashboard (BFF-Pattern, Web, Android & Docker, WebSocket)

Vollständige, **mandantenisolierte** Fullstack-Anwendung (Login, Registrierung/Anmeldung, Dashboard, Projektverwaltung & Profil) nach dem **BFF-Pattern (Backend for Frontend)** mit **Golang Core-Backend**, **WebSocket Realtime-Hub**, **Web-BFF (`HttpOnly` Session-Cookies)**, **Mobile-BFF (Bearer-Token für Android)**, **PostgreSQL 16** und einem **Flutter Frontend** für **Web** und **Android**, komplett containerisiert mit **Docker**.

---

## Architektur (BFF-Pattern + WebSocket)

```text
Flutter Web (Browser) ──► Nginx (:3000) ──► Web-BFF (Go :8081)    ──┐
  (HttpOnly Cookie +        /api/*            Cookie ↔ JWT in DB     │
   WebSocket /api/ws,       /api/ws           WS-Upgrade Proxy       ├──► Core-Backend (Go :8080, intern) ──► PostgreSQL 16 (:5432)
   kein JWT im Browser!)                                             │      - Realtime WebSocket-Hub            - users (Profil + Avatar)
                                                                     │      - Strikte Mandantenisolierung       - user_sessions (JWT-Hashes)
Flutter Android App ──────────────────────► Mobile-BFF (Go :8082) ──┘        (WHERE user_id = $1)               - web_bff_sessions (Cookie-IDs)
  (Bearer Token +                             Mobile-API & WS-Proxy                                             - projects (pro Benutzer)
   WebSocket /api/ws)                                                                                           - user_activities (pro Benutzer)
```

### Dienste & Ordner
- **`backend/`** – Internes **Golang Core-Backend** (`:8080`, nicht direkt nach außen exponiert):
  - Authentifizierung mit `bcrypt`, eindeutiger JWT-ID (`jti`) & Sitzungsprüfung gegen PostgreSQL (`user_sessions` + E-Mail-Abgleich).
  - Mandantenisolierte REST-APIs für Profil & Profilbild, Dashboard-Kennzahlen, Aktivitäten (`user_activities`) und Projekte (`projects` CRUD).
  - **WebSocket-Hub (`GET /api/ws`)**: Hält aktive Verbindungen pro Benutzer und synchronisiert Events (`logout_all`, `profile_updated`, `projects_updated`) in Echtzeit an alle verbundenen Web- und Android-Clients.
- **`bff/web/`** – **Web-BFF** (`:8081`, über Nginx unter `/api/` und `/api/ws` erreichbar):
  - Speichert das Core-JWT serverseitig in PostgreSQL (`web_bff_sessions`) und sendet dem Browser **nur ein `HttpOnly`, `SameSite=Lax` Session-Cookie** (`goflutter_sid`).
  - Entfernt das `token`-Feld aus Login-/Registrierungsantworten – JavaScript und `localStorage` im Browser sehen niemals ein JWT.
  - Injiziert beim WebSocket-Upgrade (`/api/ws`) das serverseitige Bearer-Token gegenüber dem Core-Backend und widerruft beim Kontowechsel oder `logout-all` alle betroffenen Web-Sitzungen.
- **`bff/mobile/`** – **Mobile-BFF** (`:8082`):
  - Einstiegspunkt für die Flutter-Android-App mit Bearer-Token, kompaktem Mobile-Dashboard-Feed, Projekt-CRUD und WebSocket-Proxy (`/api/ws`).
- **`frontend/`** – **Flutter App** (Material 3, Web & Android):
  - Login- & Registrierungsansicht mit Validierung und Demo-Button.
  - Geschützter Router (`MaterialApp.router` mit History-Ersetzung): Nach der Anmeldung führt **Browser-Zurück** niemals zurück zur Login-Ansicht.
  - Responsive Seitennavigation (einklappbare Sidebar im Web ≥ 900 px, `NavigationDrawer` auf Android).
  - Ansichten: **Übersicht**, **Projekte** (Anlegen, Bearbeiten, Löschen, Filtern & Suchen), **Benutzerdaten** (Profilbild-Upload für Web & Android + vollständiges Datenformular), **Einstellungen** (Hell/Dunkel/System + BFF-Status).
  - **Frische Daten bei jedem View-Wechsel** & **Pull-to-Refresh** in allen Ansichten (Web & Android).

---

## Multi-Tenant Datenisolierung & Realtime-Abmelden

### Mandantenisolierung pro E-Mail-Adresse
- **Backend & Datenbank**: Alle Dashboard-Kennzahlen, Aktivitäten und Projekte werden strikt über die verifizierte `user_id` aus der Sitzung abgefragt (`WHERE user_id = $1`). Fremde Projekt-IDs liefern `404 Not Found`. Authentifizierte Antworten senden `Cache-Control: no-store, private`.
- **Getrennte Workspaces**: Nur das Demo-Konto (`demo@example.com`) erhält vorbefüllte Beispielprojekte. Jede neu registrierte E-Mail-Adresse startet mit einem eigenen, leeren Workspace.
- **Frontend**: Bei Konto- oder View-Wechsel werden alle Ansichten über mandantenspezifische Widget-Keys neu aufgebaut, verspätete Async-Antworten verworfen und die Daten der aktiven View sofort frisch vom Backend geladen.

### Abmelden: Alle Geräte (Realtime WebSocket) vs. Aktuelles Gerät
- **Nav Drawer / Seitenleiste → „Von allen Geräten abmelden“** (`POST /api/auth/logout-all`):
  - Widerruft alle aktiven Sitzungen des Benutzers in PostgreSQL (`user_sessions` & `web_bff_sessions`).
  - Sendet sofort ein WebSocket-Event (`{"type": "logout_all"}`) an alle anderen verbundenen Geräte (Web-Tabs & Android), die daraufhin **in Echtzeit** abgemeldet und auf `/login` geleitet werden.
- **Einstellungen → „Von diesem Gerät abmelden“** (`POST /api/auth/logout`):
  - Beendet ausschließlich die Sitzung des aktuellen Geräts – andere angemeldete Geräte bleiben aktiv.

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
Beim ersten Start wird automatisch ein Demo-Konto mit Beispielprojekten in PostgreSQL angelegt:
- **E-Mail**: `demo@example.com`
- **Passwort**: `Demo1234!`

---

## Android starten oder APK mit Docker bauen

Stelle sicher, dass der Docker-Stack läuft (`docker compose up -d postgres backend mobile-bff`). Die Android-App spricht standardmäßig das **Mobile-BFF auf Port `8082`** an (inkl. WebSocket unter `ws://<HOST>:8082/api/ws`).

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

Voraussetzung für Android-Builds: **JDK 17 oder 21** (Gradle `8.14.3`, AGP `8.11.1`, Kotlin `2.2.20`). Falls lokal z. B. JDK 25 aktiv ist, kann Flutter gezielt auf JDK 21 gesetzt werden:
```bash
flutter config --jdk-dir="<PFAD-ZU-JDK-21>"
```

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
| `POST` | `/api/auth/register` | Öffentlich | Öffentlich | Registriert Nutzer mit eigenem isolierten Workspace in PostgreSQL |
| `POST` | `/api/auth/login` | Öffentlich | Öffentlich | Prüft Login gegen PostgreSQL (`bcrypt`) & startet Sitzung |
| `POST` | `/api/auth/logout` | `HttpOnly` Cookie | `Bearer <JWT>` | Meldet **nur das aktuelle Gerät** ab |
| `POST` | `/api/auth/logout-all` | `HttpOnly` Cookie | `Bearer <JWT>` | Meldet **alle Geräte** ab & sendet Realtime-WebSocket-Event (`logout_all`) |
| `GET` | `/api/ws` *(WebSocket)* | `HttpOnly` Cookie | `Bearer <JWT>` | Realtime-Verbindung für `logout_all`, `profile_updated` & `projects_updated` |
| `GET` | `/api/auth/me` | `HttpOnly` Cookie | `Bearer <JWT>` | Aktuelles Benutzerprofil (inkl. Profilbild & `last_login_at`) |
| `PUT` | `/api/auth/me` | `HttpOnly` Cookie | `Bearer <JWT>` | Speichert Profilbild & Benutzerdaten in PostgreSQL |
| `GET` | `/api/dashboard` | `HttpOnly` Cookie | `Bearer <JWT>` | Mandantenisoliertes Dashboard (eigene Projekte, Aufgaben, Sitzungen & Aktivitäten) |
| `GET` | `/api/projects` | `HttpOnly` Cookie | `Bearer <JWT>` | Listet alle eigenen Projekte des angemeldeten Kontos |
| `POST` | `/api/projects` | `HttpOnly` Cookie | `Bearer <JWT>` | Legt ein neues Projekt im eigenen Workspace an |
| `PUT` | `/api/projects/{id}` | `HttpOnly` Cookie | `Bearer <JWT>` | Aktualisiert ein eigenes Projekt (`404` bei fremder ID) |
| `DELETE` | `/api/projects/{id}` | `HttpOnly` Cookie | `Bearer <JWT>` | Löscht ein eigenes Projekt (`404` bei fremder ID) |
