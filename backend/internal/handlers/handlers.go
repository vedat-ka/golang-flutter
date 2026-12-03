// Package handlers implementiert alle HTTP- und WebSocket-Endpunkte des Core-Backends
// (Healthcheck, Authentifizierung, Profilverwaltung, Dashboard, Projekt-CRUD und Realtime-Socket).
package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"net/mail"
	"strconv"
	"strings"
	"time"

	"github.com/gorilla/websocket"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"

	"golang-flutter-backend/internal/auth"
	"golang-flutter-backend/internal/middleware"
	"golang-flutter-backend/internal/models"
	"golang-flutter-backend/internal/realtime"
)

const (
	maxRequestBodyBytes = 4 << 20 // 4 MB (ausreichend für Profilbild als Base64)
	maxAvatarDataLen    = 3 << 20 // 3 MB Base64-String
	userColumns         = `id, name, email, role, avatar_data, phone, birth_date, company, address, postal_code, city, bio, created_at, last_login_at`
)

// Handler bündelt die Abhängigkeiten (Datenbankpool, JWT-TokenManager und WebSocket-Hub)
// für alle API-Endpunkte.
type Handler struct {
	pool   *pgxpool.Pool
	tokens *auth.TokenManager
	hub    *realtime.Hub
}

// wsUpgrader wertet eingehende HTTP-Anfragen auf /api/ws zu WebSocket-Verbindungen auf.
// CheckOrigin erlaubt alle Origins, da das Core-Backend ausschließlich intern hinter Web- und Mobile-BFF läuft.
var wsUpgrader = websocket.Upgrader{
	ReadBufferSize:  1024,
	WriteBufferSize: 1024,
	CheckOrigin: func(r *http.Request) bool {
		return true
	},
}

// New erstellt eine neue Handler-Instanz mit Datenbankpool, TokenManager und Realtime-Hub.
func New(pool *pgxpool.Pool, tokens *auth.TokenManager, hub *realtime.Hub) *Handler {
	return &Handler{
		pool:   pool,
		tokens: tokens,
		hub:    hub,
	}
}

// scanUser liest eine einzelne PostgreSQL-Ergebniszeile (passend zu userColumns) in das User-Struct ein.
func scanUser(row pgx.Row, u *models.User) error {
	return row.Scan(
		&u.ID,
		&u.Name,
		&u.Email,
		&u.Role,
		&u.AvatarData,
		&u.Phone,
		&u.BirthDate,
		&u.Company,
		&u.Address,
		&u.PostalCode,
		&u.City,
		&u.Bio,
		&u.CreatedAt,
		&u.LastLoginAt,
	)
}

// Health beantwortet GET /api/health und prüft per Ping, ob PostgreSQL erreichbar ist.
func (h *Handler) Health(w http.ResponseWriter, r *http.Request) {
	if err := h.pool.Ping(r.Context()); err != nil {
		writeError(w, http.StatusServiceUnavailable, "Datenbank nicht erreichbar")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"status":    "ok",
		"database":  "postgresql",
		"timestamp": time.Now().UTC().Format(time.RFC3339),
	})
}

// Register verarbeitet POST /api/auth/register:
// Validiert Name, E-Mail und Passwort, hasht das Passwort mit bcrypt, legt einen neuen Benutzer
// samt eigenem leeren Workspace an, erzeugt ein JWT mit Sitzung in user_sessions und protokolliert die Registrierung.
func (h *Handler) Register(w http.ResponseWriter, r *http.Request) {
	var req models.RegisterRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "Ungültiges JSON-Format")
		return
	}

	req.Name = strings.TrimSpace(req.Name)
	req.Email = strings.ToLower(strings.TrimSpace(req.Email))

	if len(req.Name) < 2 {
		writeError(w, http.StatusBadRequest, "Bitte gib einen Namen mit mindestens 2 Zeichen ein")
		return
	}
	if _, err := mail.ParseAddress(req.Email); err != nil {
		writeError(w, http.StatusBadRequest, "Bitte gib eine gültige E-Mail-Adresse ein")
		return
	}
	if len(req.Password) < 6 {
		writeError(w, http.StatusBadRequest, "Das Passwort muss mindestens 6 Zeichen lang sein")
		return
	}

	hash, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Passwort konnte nicht verarbeitet werden")
		return
	}

	var user models.User
	err = scanUser(
		h.pool.QueryRow(
			r.Context(),
			`INSERT INTO users (name, email, password_hash, last_login_at)
			 VALUES ($1, $2, $3, NOW())
			 RETURNING `+userColumns,
			req.Name, req.Email, string(hash),
		),
		&user,
	)
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			writeError(w, http.StatusConflict, "Ein Konto mit dieser E-Mail-Adresse existiert bereits")
			return
		}
		writeError(w, http.StatusInternalServerError, "Benutzer konnte nicht registriert werden")
		return
	}

	token, expiresAt, err := h.tokens.Generate(user.ID, user.Email)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Token konnte nicht erstellt werden")
		return
	}

	if err := h.createSession(r, user.ID, token, expiresAt); err != nil {
		writeError(w, http.StatusInternalServerError, "Sitzung konnte nicht in PostgreSQL gespeichert werden")
		return
	}

	h.recordActivity(
		r.Context(),
		user.ID,
		"Konto registriert",
		fmt.Sprintf("Eigener Workspace für %s wurde erstellt", user.Email),
		"success",
	)

	writeJSON(w, http.StatusCreated, models.AuthResponse{
		Token: token,
		User:  user,
	})
}

// Login verarbeitet POST /api/auth/login:
// Prüft E-Mail und Passwort-Hash (bcrypt) gegen PostgreSQL, aktualisiert last_login_at,
// stellt ein neues eindeutiges JWT aus, speichert die Sitzung in user_sessions und protokolliert die Anmeldung.
func (h *Handler) Login(w http.ResponseWriter, r *http.Request) {
	var req models.LoginRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "Ungültiges JSON-Format")
		return
	}

	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	if req.Email == "" || req.Password == "" {
		writeError(w, http.StatusBadRequest, "E-Mail-Adresse und Passwort sind erforderlich")
		return
	}

	var user models.User
	err := h.pool.QueryRow(
		r.Context(),
		`SELECT id, name, email, password_hash, role, avatar_data, phone, birth_date, company, address, postal_code, city, bio, created_at, last_login_at
		 FROM users WHERE email = $1`,
		req.Email,
	).Scan(
		&user.ID,
		&user.Name,
		&user.Email,
		&user.PasswordHash,
		&user.Role,
		&user.AvatarData,
		&user.Phone,
		&user.BirthDate,
		&user.Company,
		&user.Address,
		&user.PostalCode,
		&user.City,
		&user.Bio,
		&user.CreatedAt,
		&user.LastLoginAt,
	)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			writeError(w, http.StatusUnauthorized, "E-Mail-Adresse oder Passwort ist falsch")
			return
		}
		writeError(w, http.StatusInternalServerError, "Anmeldung fehlgeschlagen")
		return
	}

	if err := bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(req.Password)); err != nil {
		writeError(w, http.StatusUnauthorized, "E-Mail-Adresse oder Passwort ist falsch")
		return
	}

	var lastLogin time.Time
	if err := h.pool.QueryRow(
		r.Context(),
		`UPDATE users SET last_login_at = NOW() WHERE id = $1 RETURNING last_login_at`,
		user.ID,
	).Scan(&lastLogin); err == nil {
		user.LastLoginAt = &lastLogin
	}

	token, expiresAt, err := h.tokens.Generate(user.ID, user.Email)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Token konnte nicht erstellt werden")
		return
	}

	if err := h.createSession(r, user.ID, token, expiresAt); err != nil {
		writeError(w, http.StatusInternalServerError, "Sitzung konnte nicht in PostgreSQL gespeichert werden")
		return
	}

	h.recordActivity(
		r.Context(),
		user.ID,
		"Erfolgreiche Anmeldung",
		fmt.Sprintf("%s über PostgreSQL verifiziert & angemeldet", user.Email),
		"success",
	)

	writeJSON(w, http.StatusOK, models.AuthResponse{
		Token: token,
		User:  user,
	})
}

// Logout verarbeitet POST /api/auth/logout und widerruft ausschließlich die Sitzung des aktuellen Geräts
// anhand des Token-Hashes (andere angemeldete Geräte desselben Benutzers bleiben aktiv).
func (h *Handler) Logout(w http.ResponseWriter, r *http.Request) {
	tokenHash, ok := middleware.TokenHashFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}

	_, err := h.pool.Exec(
		r.Context(),
		`UPDATE user_sessions SET revoked_at = NOW() WHERE token_hash = $1 AND revoked_at IS NULL`,
		tokenHash,
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Abmeldung konnte nicht gespeichert werden")
		return
	}

	writeJSON(w, http.StatusOK, map[string]string{"status": "abgemeldet"})
}

// LogoutAll verarbeitet POST /api/auth/logout-all:
// Widerruft alle offenen Sitzungen des Benutzers in PostgreSQL, protokolliert das Ereignis
// und sendet über den WebSocket-Hub sofort ein "logout_all"-Event an alle verbundenen Geräte.
func (h *Handler) LogoutAll(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}

	_, err := h.pool.Exec(
		r.Context(),
		`UPDATE user_sessions
		 SET revoked_at = NOW()
		 WHERE user_id = $1 AND revoked_at IS NULL`,
		userID,
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Sitzungen konnten nicht widerrufen werden")
		return
	}

	h.recordActivity(
		r.Context(),
		userID,
		"Von allen Geräten abgemeldet",
		"Alle aktiven Sitzungen wurden beendet (Realtime-Benachrichtigung gesendet)",
		"info",
	)

	if h.hub != nil {
		h.hub.NotifyLogoutAll(userID, "Du wurdest auf allen Geräten abgemeldet.")
	}

	writeJSON(w, http.StatusOK, map[string]string{"status": "alle_abgemeldet"})
}

// WebSocket verarbeitet GET /api/ws (geschützt durch die Auth-Middleware):
// Führt das WebSocket-Upgrade durch, registriert die Verbindung im Realtime-Hub unter der Benutzer-ID
// und hält den Socket über client.Run() für Live-Events offen.
func (h *Handler) WebSocket(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}
	tokenHash, _ := middleware.TokenHashFromContext(r.Context())

	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}

	client := h.hub.NewClient(userID, tokenHash, conn)
	h.hub.Register(client)
	client.Run()
}

// Me verarbeitet GET /api/auth/me und liefert das aktuelle Benutzerprofil aus PostgreSQL zurück.
func (h *Handler) Me(w http.ResponseWriter, r *http.Request) {
	user, ok := h.loadCurrentUser(w, r)
	if !ok {
		return
	}
	writeJSON(w, http.StatusOK, user)
}

// UpdateProfile verarbeitet PUT /api/auth/me:
// Validiert Profildaten sowie optional das Base64-Profilbild (PNG/JPEG/WebP, max. 2 MB),
// speichert die Änderungen in PostgreSQL, legt einen Aktivitätseintrag an und sendet ein "profile_updated"-WebSocket-Event.
func (h *Handler) UpdateProfile(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}

	var req models.UpdateProfileRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "Ungültiges JSON-Format oder Bilddatei zu groß (max. 3 MB)")
		return
	}

	req.Name = strings.TrimSpace(req.Name)
	req.Phone = strings.TrimSpace(req.Phone)
	req.BirthDate = strings.TrimSpace(req.BirthDate)
	req.Company = strings.TrimSpace(req.Company)
	req.Address = strings.TrimSpace(req.Address)
	req.PostalCode = strings.TrimSpace(req.PostalCode)
	req.City = strings.TrimSpace(req.City)
	req.Bio = strings.TrimSpace(req.Bio)

	if len(req.Name) < 2 {
		writeError(w, http.StatusBadRequest, "Bitte gib einen Namen mit mindestens 2 Zeichen ein")
		return
	}

	if req.AvatarData != nil {
		avatar := strings.TrimSpace(*req.AvatarData)
		if avatar != "" {
			if len(avatar) > maxAvatarDataLen {
				writeError(w, http.StatusBadRequest, "Das Profilbild ist zu groß (maximal 2 MB)")
				return
			}
			if !isAllowedAvatarDataURL(avatar) {
				writeError(w, http.StatusBadRequest, "Nur PNG, JPEG oder WebP Bilder sind erlaubt")
				return
			}
		}
		req.AvatarData = &avatar
	}

	var user models.User
	var err error
	if req.AvatarData != nil {
		err = scanUser(
			h.pool.QueryRow(
				r.Context(),
				`UPDATE users
				 SET name = $1, phone = $2, birth_date = $3, company = $4,
				     address = $5, postal_code = $6, city = $7, bio = $8, avatar_data = $9
				 WHERE id = $10
				 RETURNING `+userColumns,
				req.Name, req.Phone, req.BirthDate, req.Company,
				req.Address, req.PostalCode, req.City, req.Bio, *req.AvatarData, userID,
			),
			&user,
		)
	} else {
		err = scanUser(
			h.pool.QueryRow(
				r.Context(),
				`UPDATE users
				 SET name = $1, phone = $2, birth_date = $3, company = $4,
				     address = $5, postal_code = $6, city = $7, bio = $8
				 WHERE id = $9
				 RETURNING `+userColumns,
				req.Name, req.Phone, req.BirthDate, req.Company,
				req.Address, req.PostalCode, req.City, req.Bio, userID,
			),
			&user,
		)
	}

	if err != nil {
		writeError(w, http.StatusInternalServerError, "Benutzerdaten konnten nicht aktualisiert werden")
		return
	}

	h.recordActivity(
		r.Context(),
		userID,
		"Benutzerdaten aktualisiert",
		fmt.Sprintf("Profil von %s wurde in PostgreSQL gespeichert", user.Email),
		"info",
	)

	if h.hub != nil {
		h.hub.NotifyProfileUpdated(userID)
	}

	writeJSON(w, http.StatusOK, user)
}

// isAllowedAvatarDataURL prüft, ob ein Base64-Data-URL-String ein erlaubtes Bildformat (PNG, JPEG, WebP) hat.
func isAllowedAvatarDataURL(data string) bool {
	return strings.HasPrefix(data, "data:image/png;base64,") ||
		strings.HasPrefix(data, "data:image/jpeg;base64,") ||
		strings.HasPrefix(data, "data:image/jpg;base64,") ||
		strings.HasPrefix(data, "data:image/webp;base64,")
}

// Dashboard verarbeitet GET /api/dashboard und liefert mandantenisolierte Kennzahlen
// (eigene Projekte, offene Aufgaben, eigene aktive Sitzungen, Profilstatus) sowie die letzten 10 Aktivitäten des Benutzers.
func (h *Handler) Dashboard(w http.ResponseWriter, r *http.Request) {
	user, ok := h.loadCurrentUser(w, r)
	if !ok {
		return
	}

	var totalProjects int64
	var activeProjects int64
	var completedProjects int64
	var openTasks int64
	_ = h.pool.QueryRow(
		r.Context(),
		`SELECT
			COUNT(*),
			COUNT(*) FILTER (WHERE status = 'Aktiv'),
			COUNT(*) FILTER (WHERE status = 'Abgeschlossen'),
			COALESCE(SUM(open_tasks) FILTER (WHERE status <> 'Abgeschlossen'), 0)
		 FROM projects
		 WHERE user_id = $1`,
		user.ID,
	).Scan(&totalProjects, &activeProjects, &completedProjects, &openTasks)

	var activeSessions int64
	_ = h.pool.QueryRow(
		r.Context(),
		`SELECT COUNT(*)
		 FROM user_sessions
		 WHERE user_id = $1 AND revoked_at IS NULL AND expires_at > NOW()`,
		user.ID,
	).Scan(&activeSessions)

	profilePercent := computeProfileCompletionPercent(user)

	activities := make([]models.ActivityItem, 0, 10)
	rows, err := h.pool.Query(
		r.Context(),
		`SELECT id, title, subtitle, status, created_at
		 FROM user_activities
		 WHERE user_id = $1
		 ORDER BY created_at DESC, id DESC
		 LIMIT 10`,
		user.ID,
	)
	if err == nil {
		defer rows.Close()
		for rows.Next() {
			var id int64
			var title, subtitle, status string
			var createdAt time.Time
			if scanErr := rows.Scan(&id, &title, &subtitle, &status, &createdAt); scanErr == nil {
				activities = append(activities, models.ActivityItem{
					ID:        fmt.Sprintf("act-%d", id),
					Title:     title,
					Subtitle:  subtitle,
					Timestamp: formatRelativeTime(createdAt),
					Status:    status,
				})
			}
		}
	}

	projectSummary := "Keine Projekte"
	if totalProjects > 0 {
		projectSummary = fmt.Sprintf("%d aktiv · %d fertig", activeProjects, completedProjects)
	}

	taskSummary := "Alles erledigt"
	if openTasks > 0 {
		taskSummary = fmt.Sprintf("In %d Projekt(en)", totalProjects-completedProjects)
	}

	response := models.DashboardResponse{
		TenantEmail: user.Email,
		User:        user,
		Stats: []models.DashboardStat{
			{
				Label:  "Meine Projekte",
				Value:  fmt.Sprintf("%d", totalProjects),
				Change: projectSummary,
				Icon:   "folder",
			},
			{
				Label:  "Offene Aufgaben",
				Value:  fmt.Sprintf("%d", openTasks),
				Change: taskSummary,
				Icon:   "task",
			},
			{
				Label:  "Eigene Sitzungen",
				Value:  fmt.Sprintf("%d", activeSessions),
				Change: "Nur dein Konto",
				Icon:   "check",
			},
			{
				Label:  "Profilstatus",
				Value:  fmt.Sprintf("%d%%", profilePercent),
				Change: user.Role,
				Icon:   "people",
			},
		},
		Activities: activities,
	}

	writeJSON(w, http.StatusOK, response)
}

// ListProjects verarbeitet GET /api/projects und liefert alle Projekte des angemeldeten Benutzers
// (strikt gefiltert per user_id), sortiert nach letzter Aktualisierung.
func (h *Handler) ListProjects(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}

	rows, err := h.pool.Query(
		r.Context(),
		`SELECT id, name, description, status, progress, platform, open_tasks, created_at, updated_at
		 FROM projects
		 WHERE user_id = $1
		 ORDER BY updated_at DESC, id DESC`,
		userID,
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Projekte konnten nicht geladen werden")
		return
	}
	defer rows.Close()

	projects := make([]models.Project, 0)
	for rows.Next() {
		var p models.Project
		if err := rows.Scan(
			&p.ID, &p.Name, &p.Description, &p.Status,
			&p.Progress, &p.Platform, &p.OpenTasks, &p.CreatedAt, &p.UpdatedAt,
		); err != nil {
			writeError(w, http.StatusInternalServerError, "Projektdaten konnten nicht gelesen werden")
			return
		}
		projects = append(projects, p)
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"projects": projects,
	})
}

// CreateProject verarbeitet POST /api/projects:
// Validiert die Eingaben, legt ein neues Projekt für den angemeldeten Benutzer an,
// speichert eine Aktivität und informiert alle verbundenen Geräte per "projects_updated"-WebSocket-Event.
func (h *Handler) CreateProject(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}

	var req models.ProjectRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "Ungültiges JSON-Format")
		return
	}

	normalized, errMsg := validateProjectRequest(req)
	if errMsg != "" {
		writeError(w, http.StatusBadRequest, errMsg)
		return
	}

	var p models.Project
	err := h.pool.QueryRow(
		r.Context(),
		`INSERT INTO projects (user_id, name, description, status, progress, platform, open_tasks)
		 VALUES ($1, $2, $3, $4, $5, $6, $7)
		 RETURNING id, name, description, status, progress, platform, open_tasks, created_at, updated_at`,
		userID, normalized.Name, normalized.Description, normalized.Status,
		normalized.Progress, normalized.Platform, normalized.OpenTasks,
	).Scan(
		&p.ID, &p.Name, &p.Description, &p.Status,
		&p.Progress, &p.Platform, &p.OpenTasks, &p.CreatedAt, &p.UpdatedAt,
	)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Projekt konnte nicht erstellt werden")
		return
	}

	h.recordActivity(
		r.Context(),
		userID,
		"Projekt erstellt",
		fmt.Sprintf("„%s“ (%s) wurde angelegt", p.Name, p.Status),
		"success",
	)

	if h.hub != nil {
		h.hub.NotifyProjectsUpdated(userID)
	}

	writeJSON(w, http.StatusCreated, p)
}

// UpdateProject verarbeitet PUT /api/projects/{id}:
// Aktualisiert ein Projekt ausschließlich dann, wenn es dem angemeldeten Benutzer gehört (sonst HTTP 404),
// protokolliert die Änderung und sendet ein "projects_updated"-WebSocket-Event.
func (h *Handler) UpdateProject(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}

	projectID, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil || projectID <= 0 {
		writeError(w, http.StatusBadRequest, "Ungültige Projekt-ID")
		return
	}

	var req models.ProjectRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "Ungültiges JSON-Format")
		return
	}

	normalized, errMsg := validateProjectRequest(req)
	if errMsg != "" {
		writeError(w, http.StatusBadRequest, errMsg)
		return
	}

	var p models.Project
	err = h.pool.QueryRow(
		r.Context(),
		`UPDATE projects
		 SET name = $1, description = $2, status = $3, progress = $4,
		     platform = $5, open_tasks = $6, updated_at = NOW()
		 WHERE id = $7 AND user_id = $8
		 RETURNING id, name, description, status, progress, platform, open_tasks, created_at, updated_at`,
		normalized.Name, normalized.Description, normalized.Status, normalized.Progress,
		normalized.Platform, normalized.OpenTasks, projectID, userID,
	).Scan(
		&p.ID, &p.Name, &p.Description, &p.Status,
		&p.Progress, &p.Platform, &p.OpenTasks, &p.CreatedAt, &p.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			writeError(w, http.StatusNotFound, "Projekt nicht gefunden")
			return
		}
		writeError(w, http.StatusInternalServerError, "Projekt konnte nicht aktualisiert werden")
		return
	}

	h.recordActivity(
		r.Context(),
		userID,
		"Projekt aktualisiert",
		fmt.Sprintf("„%s“ – %s (%d%%)", p.Name, p.Status, int(math.Round(p.Progress*100))),
		"info",
	)

	if h.hub != nil {
		h.hub.NotifyProjectsUpdated(userID)
	}

	writeJSON(w, http.StatusOK, p)
}

// DeleteProject verarbeitet DELETE /api/projects/{id}:
// Löscht ein Projekt ausschließlich im Mandantenbereich des angemeldeten Benutzers (sonst HTTP 404),
// protokolliert den Vorgang und sendet ein "projects_updated"-WebSocket-Event.
func (h *Handler) DeleteProject(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return
	}

	projectID, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil || projectID <= 0 {
		writeError(w, http.StatusBadRequest, "Ungültige Projekt-ID")
		return
	}

	var deletedName string
	err = h.pool.QueryRow(
		r.Context(),
		`DELETE FROM projects WHERE id = $1 AND user_id = $2 RETURNING name`,
		projectID, userID,
	).Scan(&deletedName)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			writeError(w, http.StatusNotFound, "Projekt nicht gefunden")
			return
		}
		writeError(w, http.StatusInternalServerError, "Projekt konnte nicht gelöscht werden")
		return
	}

	h.recordActivity(
		r.Context(),
		userID,
		"Projekt gelöscht",
		fmt.Sprintf("„%s“ wurde aus deinem Workspace entfernt", deletedName),
		"info",
	)

	if h.hub != nil {
		h.hub.NotifyProjectsUpdated(userID)
	}

	writeJSON(w, http.StatusOK, map[string]string{"status": "gelöscht"})
}

// validateProjectRequest bereinigt und prüft Projekt-Eingaben (Name, Status, Plattform, Fortschritt, offene Aufgaben).
// Bei Status "Abgeschlossen" werden Fortschritt automatisch auf 100 % und offene Aufgaben auf 0 gesetzt.
func validateProjectRequest(req models.ProjectRequest) (models.ProjectRequest, string) {
	req.Name = strings.TrimSpace(req.Name)
	req.Description = strings.TrimSpace(req.Description)
	req.Status = strings.TrimSpace(req.Status)
	req.Platform = strings.TrimSpace(req.Platform)

	if len(req.Name) < 2 {
		return req, "Der Projektname muss mindestens 2 Zeichen lang sein"
	}
	if len(req.Name) > 120 {
		return req, "Der Projektname darf maximal 120 Zeichen lang sein"
	}
	switch req.Status {
	case "", "Aktiv":
		req.Status = "Aktiv"
	case "Abgeschlossen", "Geplant":
	default:
		return req, "Ungültiger Projektstatus (erlaubt: Aktiv, Abgeschlossen, Geplant)"
	}
	if req.Platform == "" {
		req.Platform = "Web & Android"
	}
	if req.Progress < 0 {
		req.Progress = 0
	} else if req.Progress > 1 {
		req.Progress = 1
	}
	if req.Status == "Abgeschlossen" {
		req.Progress = 1.0
		req.OpenTasks = 0
	}
	if req.OpenTasks < 0 {
		req.OpenTasks = 0
	}
	return req, ""
}

// recordActivity speichert einen neuen mandantenspezifischen Aktivitätseintrag in user_activities.
func (h *Handler) recordActivity(ctx context.Context, userID int64, title, subtitle, status string) {
	_, _ = h.pool.Exec(
		ctx,
		`INSERT INTO user_activities (user_id, title, subtitle, status)
		 VALUES ($1, $2, $3, $4)`,
		userID, title, subtitle, status,
	)
}

// computeProfileCompletionPercent berechnet den prozentualen Ausfüllgrad (0–100 %) anhand von 9 Profilfeldern.
func computeProfileCompletionPercent(u models.User) int {
	fields := []string{
		u.Name,
		u.AvatarData,
		u.Phone,
		u.BirthDate,
		u.Company,
		u.Address,
		u.PostalCode,
		u.City,
		u.Bio,
	}
	filled := 0
	for _, f := range fields {
		if strings.TrimSpace(f) != "" {
			filled++
		}
	}
	return int(math.Round(float64(filled) / float64(len(fields)) * 100))
}

// formatRelativeTime formatiert einen Zeitstempel benutzerfreundlich auf Deutsch
// ("Gerade eben", "vor X Min.", "vor X Std." oder "TT.MM.JJJJ").
func formatRelativeTime(ts time.Time) string {
	d := time.Since(ts)
	if d < time.Minute {
		return "Gerade eben"
	}
	if d < time.Hour {
		return fmt.Sprintf("vor %d Min.", int(d.Minutes()))
	}
	if d < 24*time.Hour {
		return fmt.Sprintf("vor %d Std.", int(d.Hours()))
	}
	return ts.Local().Format("02.01.2006")
}

// createSession speichert den SHA-256-Hash eines frisch erzeugten JWT samt User-Agent und Ablaufzeit
// in user_sessions, sodass die Sitzung serverseitig geprüft und widerrufen werden kann.
func (h *Handler) createSession(r *http.Request, userID int64, token string, expiresAt time.Time) error {
	tokenHash := auth.HashToken(token)
	userAgent := r.UserAgent()
	if len(userAgent) > 255 {
		userAgent = userAgent[:255]
	}

	_, err := h.pool.Exec(
		r.Context(),
		`INSERT INTO user_sessions (user_id, token_hash, user_agent, expires_at)
		 VALUES ($1, $2, $3, $4)`,
		userID, tokenHash, userAgent, expiresAt,
	)
	return err
}

// loadCurrentUser lädt das vollständige Profil des aktuell authentifizierten Benutzers anhand der Context-UserID.
// Bei fehlender Autorisierung oder Fehler wird direkt eine HTTP-Fehlerantwort geschrieben.
func (h *Handler) loadCurrentUser(w http.ResponseWriter, r *http.Request) (models.User, bool) {
	userID, ok := middleware.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "Nicht autorisiert")
		return models.User{}, false
	}

	var user models.User
	err := scanUser(
		h.pool.QueryRow(
			r.Context(),
			`SELECT `+userColumns+` FROM users WHERE id = $1`,
			userID,
		),
		&user,
	)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			writeError(w, http.StatusUnauthorized, "Benutzer nicht gefunden")
			return models.User{}, false
		}
		writeError(w, http.StatusInternalServerError, "Benutzerdaten konnten nicht geladen werden")
		return models.User{}, false
	}

	return user, true
}

// decodeJSON liest den Request-Body bis maxRequestBodyBytes (4 MB) und dekodiert ihn in dst.
func decodeJSON(r *http.Request, dst any) error {
	defer r.Body.Close()
	dec := json.NewDecoder(http.MaxBytesReader(nil, r.Body, maxRequestBodyBytes))
	return dec.Decode(dst)
}

// writeJSON sendet eine UTF-8-JSON-Antwort mit dem angegebenen HTTP-Statuscode.
func writeJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}

// writeError sendet eine standardisierte JSON-Fehlermeldung im Format {"error": message}.
func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}
