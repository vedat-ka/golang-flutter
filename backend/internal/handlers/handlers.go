package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/mail"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"

	"golang-flutter-backend/internal/auth"
	"golang-flutter-backend/internal/middleware"
	"golang-flutter-backend/internal/models"
)

const (
	maxRequestBodyBytes = 4 << 20 // 4 MB (ausreichend für Profilbild als Base64)
	maxAvatarDataLen    = 3 << 20 // 3 MB Base64-String
	userColumns         = `id, name, email, role, avatar_data, phone, birth_date, company, address, postal_code, city, bio, created_at, last_login_at`
)

type Handler struct {
	pool   *pgxpool.Pool
	tokens *auth.TokenManager
}

func New(pool *pgxpool.Pool, tokens *auth.TokenManager) *Handler {
	return &Handler{
		pool:   pool,
		tokens: tokens,
	}
}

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

	writeJSON(w, http.StatusCreated, models.AuthResponse{
		Token: token,
		User:  user,
	})
}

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

	writeJSON(w, http.StatusOK, models.AuthResponse{
		Token: token,
		User:  user,
	})
}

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

func (h *Handler) Me(w http.ResponseWriter, r *http.Request) {
	user, ok := h.loadCurrentUser(w, r)
	if !ok {
		return
	}
	writeJSON(w, http.StatusOK, user)
}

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

	writeJSON(w, http.StatusOK, user)
}

func isAllowedAvatarDataURL(data string) bool {
	return strings.HasPrefix(data, "data:image/png;base64,") ||
		strings.HasPrefix(data, "data:image/jpeg;base64,") ||
		strings.HasPrefix(data, "data:image/jpg;base64,") ||
		strings.HasPrefix(data, "data:image/webp;base64,")
}

func (h *Handler) Dashboard(w http.ResponseWriter, r *http.Request) {
	user, ok := h.loadCurrentUser(w, r)
	if !ok {
		return
	}

	var totalUsers int64
	_ = h.pool.QueryRow(r.Context(), `SELECT COUNT(*) FROM users`).Scan(&totalUsers)

	var activeSessions int64
	_ = h.pool.QueryRow(
		r.Context(),
		`SELECT COUNT(*) FROM user_sessions WHERE revoked_at IS NULL AND expires_at > NOW()`,
	).Scan(&activeSessions)

	response := models.DashboardResponse{
		User: user,
		Stats: []models.DashboardStat{
			{
				Label:  "Registrierte Nutzer",
				Value:  fmt.Sprintf("%d", totalUsers),
				Change: "PostgreSQL live",
				Icon:   "people",
			},
			{
				Label:  "Angemeldete Sitzungen",
				Value:  fmt.Sprintf("%d", activeSessions),
				Change: "DB-verifiziert",
				Icon:   "check",
			},
			{
				Label:  "Aktive Projekte",
				Value:  "6",
				Change: "+2 diese Woche",
				Icon:   "folder",
			},
			{
				Label:  "Offene Aufgaben",
				Value:  "14",
				Change: "4 heute fällig",
				Icon:   "task",
			},
		},
		Activities: []models.ActivityItem{
			{
				ID:        "act-1",
				Title:     "Erfolgreiche Anmeldung",
				Subtitle:  fmt.Sprintf("%s über PostgreSQL verifiziert & angemeldet", user.Name),
				Timestamp: "Gerade eben",
				Status:    "success",
			},
			{
				ID:        "act-2",
				Title:     "PostgreSQL-Sitzung aktiv",
				Subtitle:  "Token-Hash in user_sessions gespeichert und bei jedem Request geprüft",
				Timestamp: "Aktiv",
				Status:    "success",
			},
			{
				ID:        "act-3",
				Title:     "Docker-Stack verbunden",
				Subtitle:  "Go-Backend, PostgreSQL 16 und Flutter-Web laufen im Compose-Netzwerk",
				Timestamp: "Heute",
				Status:    "info",
			},
			{
				ID:        "act-4",
				Title:     "Mobile & Web Synchronisierung",
				Subtitle:  "API bereit für Flutter Web & Android Clients",
				Timestamp: "Heute",
				Status:    "info",
			},
		},
	}

	writeJSON(w, http.StatusOK, response)
}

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

func decodeJSON(r *http.Request, dst any) error {
	defer r.Body.Close()
	dec := json.NewDecoder(http.MaxBytesReader(nil, r.Body, maxRequestBodyBytes))
	return dec.Decode(dst)
}

func writeJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}
