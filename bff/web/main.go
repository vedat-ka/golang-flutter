package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	sessionCookieName = "goflutter_sid"
	maxBodyBytes      = 4 << 20 // 4 MB für Profilbild-Uploads
)

type Config struct {
	Port               string
	CoreBackendURL     string
	DatabaseURL        string
	CookieSecure       bool
	SessionExpiryHours int
	CORSOrigins        string
}

func loadConfig() Config {
	expiryHours, err := strconv.Atoi(getEnv("SESSION_EXPIRY_HOURS", "24"))
	if err != nil || expiryHours <= 0 {
		expiryHours = 24
	}
	cookieSecure := strings.EqualFold(getEnv("COOKIE_SECURE", "false"), "true")

	return Config{
		Port:               getEnv("PORT", "8081"),
		CoreBackendURL:     strings.TrimRight(getEnv("CORE_BACKEND_URL", "http://backend:8080"), "/"),
		DatabaseURL:        getEnv("DATABASE_URL", "postgres://appuser:apppassword@postgres:5432/appdb?sslmode=disable"),
		CookieSecure:       cookieSecure,
		SessionExpiryHours: expiryHours,
		CORSOrigins:        getEnv("CORS_ORIGINS", "http://localhost:3000"),
	}
}

func getEnv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

type WebBFF struct {
	cfg     Config
	pool    *pgxpool.Pool
	client  *http.Client
	wsProxy *httputil.ReverseProxy
}

func main() {
	cfg := loadConfig()

	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()

	pool, err := connectDB(ctx, cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("Web-BFF Datenbankverbindung fehlgeschlagen: %v", err)
	}
	defer pool.Close()

	if err := migrate(ctx, pool); err != nil {
		log.Fatalf("Web-BFF Migration fehlgeschlagen: %v", err)
	}

	coreURL, err := url.Parse(cfg.CoreBackendURL)
	if err != nil {
		log.Fatalf("Ungültige CORE_BACKEND_URL: %v", err)
	}
	wsProxy := httputil.NewSingleHostReverseProxy(coreURL)
	origDirector := wsProxy.Director
	wsProxy.Director = func(req *http.Request) {
		origDirector(req)
		req.Host = coreURL.Host
		req.Header.Del("Cookie")
		req.Header.Set("X-BFF-Client", "web")
	}

	bff := &WebBFF{
		cfg:     cfg,
		pool:    pool,
		client:  &http.Client{Timeout: 15 * time.Second},
		wsProxy: wsProxy,
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", bff.handleHealth)
	mux.HandleFunc("POST /api/auth/login", bff.handleAuthCookie("/api/auth/login"))
	mux.HandleFunc("POST /api/auth/register", bff.handleAuthCookie("/api/auth/register"))
	mux.HandleFunc("POST /api/auth/logout", bff.handleLogout)
	mux.HandleFunc("POST /api/auth/logout-all", bff.handleLogoutAll)
	mux.HandleFunc("GET /api/ws", bff.handleWebSocket)
	mux.HandleFunc("GET /api/auth/me", bff.handleProtectedProxy("/api/auth/me", false))
	mux.HandleFunc("PUT /api/auth/me", bff.handleProtectedProxy("/api/auth/me", false))
	mux.HandleFunc("GET /api/dashboard", bff.handleProtectedProxy("/api/dashboard", true))
	mux.HandleFunc("GET /api/projects", bff.handleProtectedProxy("", false))
	mux.HandleFunc("POST /api/projects", bff.handleProtectedProxy("", false))
	mux.HandleFunc("PUT /api/projects/{id}", bff.handleProtectedProxy("", false))
	mux.HandleFunc("DELETE /api/projects/{id}", bff.handleProtectedProxy("", false))

	handler := logMiddleware(corsMiddleware(cfg.CORSOrigins)(mux))

	server := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	go func() {
		log.Printf("Web-BFF gestartet auf Port %s (Cookie Secure=%v, Core=%s)", cfg.Port, cfg.CookieSecure, cfg.CoreBackendURL)
		if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("Web-BFF Server-Fehler: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	<-stop

	shutdownCtx, shutdownCancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer shutdownCancel()
	_ = server.Shutdown(shutdownCtx)
}

func connectDB(ctx context.Context, databaseURL string) (*pgxpool.Pool, error) {
	var pool *pgxpool.Pool
	var err error
	for attempt := 1; attempt <= 15; attempt++ {
		pool, err = pgxpool.New(ctx, databaseURL)
		if err == nil {
			if pingErr := pool.Ping(ctx); pingErr == nil {
				return pool, nil
			} else {
				err = pingErr
				pool.Close()
			}
		}
		log.Printf("Web-BFF wartet auf PostgreSQL (Versuch %d/15): %v", attempt, err)
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(2 * time.Second):
		}
	}
	return nil, err
}

func migrate(ctx context.Context, pool *pgxpool.Pool) error {
	const schema = `
	CREATE TABLE IF NOT EXISTS web_bff_sessions (
		session_id TEXT PRIMARY KEY,
		user_id BIGINT,
		access_token TEXT NOT NULL,
		user_agent TEXT NOT NULL DEFAULT '',
		created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
		expires_at TIMESTAMPTZ NOT NULL,
		revoked_at TIMESTAMPTZ
	);
	ALTER TABLE web_bff_sessions ADD COLUMN IF NOT EXISTS user_id BIGINT;
	CREATE INDEX IF NOT EXISTS idx_web_bff_sessions_expires_at ON web_bff_sessions (expires_at);
	CREATE INDEX IF NOT EXISTS idx_web_bff_sessions_user_id ON web_bff_sessions (user_id);
	`
	_, err := pool.Exec(ctx, schema)
	return err
}

func (b *WebBFF) handleHealth(w http.ResponseWriter, r *http.Request) {
	if err := b.pool.Ping(r.Context()); err != nil {
		writeError(w, http.StatusServiceUnavailable, "Web-BFF Datenbank nicht erreichbar")
		return
	}

	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, b.cfg.CoreBackendURL+"/api/health", nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Core-Anfrage fehlgeschlagen")
		return
	}
	resp, err := b.client.Do(req)
	if err != nil || resp.StatusCode != http.StatusOK {
		if resp != nil {
			_ = resp.Body.Close()
		}
		writeError(w, http.StatusServiceUnavailable, "Core-Backend nicht erreichbar")
		return
	}
	_ = resp.Body.Close()

	writeJSON(w, http.StatusOK, map[string]any{
		"status":        "ok",
		"service":       "web-bff",
		"auth_mode":     "httponly-cookie",
		"cookie_secure": b.cfg.CookieSecure,
		"core_backend":  "ok",
		"timestamp":     time.Now().UTC().Format(time.RFC3339),
	})
}

func (b *WebBFF) handleAuthCookie(corePath string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		body, err := readBody(r)
		if err != nil {
			writeError(w, http.StatusBadRequest, "Anfrage konnte nicht gelesen werden")
			return
		}

		status, respBody, err := b.forwardToCore(r.Context(), http.MethodPost, corePath, body, "", r.UserAgent())
		if err != nil {
			writeError(w, http.StatusBadGateway, "Core-Backend nicht erreichbar")
			return
		}

		if status < 200 || status >= 300 {
			writeRawJSON(w, status, respBody)
			return
		}

		// Falls im Browser noch eine alte Session eines anderen Kontos aktiv war, sauber widerrufen
		if oldCookie, cErr := r.Cookie(sessionCookieName); cErr == nil && strings.TrimSpace(oldCookie.Value) != "" {
			var oldAccessToken string
			if qErr := b.pool.QueryRow(
				r.Context(),
				`UPDATE web_bff_sessions
				 SET revoked_at = NOW()
				 WHERE session_id = $1 AND revoked_at IS NULL
				 RETURNING access_token`,
				oldCookie.Value,
			).Scan(&oldAccessToken); qErr == nil && oldAccessToken != "" {
				_, _, _ = b.forwardToCore(r.Context(), http.MethodPost, "/api/auth/logout", nil, oldAccessToken, r.UserAgent())
			}
		}

		var payload map[string]any
		if err := json.Unmarshal(respBody, &payload); err != nil {
			writeError(w, http.StatusBadGateway, "Ungültige Antwort vom Core-Backend")
			return
		}

		token, _ := payload["token"].(string)
		if token == "" {
			writeError(w, http.StatusBadGateway, "Kein Token vom Core-Backend erhalten")
			return
		}

		sessionID, err := generateSessionID()
		if err != nil {
			writeError(w, http.StatusInternalServerError, "Sitzungs-ID konnte nicht erzeugt werden")
			return
		}

		expiresAt := time.Now().UTC().Add(time.Duration(b.cfg.SessionExpiryHours) * time.Hour)
		ua := r.UserAgent()
		if len(ua) > 255 {
			ua = ua[:255]
		}

		var userID *int64
		if userMap, ok := payload["user"].(map[string]any); ok {
			if idNum, ok := userMap["id"].(float64); ok && idNum > 0 {
				id := int64(idNum)
				userID = &id
			}
		}

		_, err = b.pool.Exec(
			r.Context(),
			`INSERT INTO web_bff_sessions (session_id, user_id, access_token, user_agent, expires_at)
			 VALUES ($1, $2, $3, $4, $5)`,
			sessionID, userID, token, ua, expiresAt,
		)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "Web-Sitzung konnte nicht in PostgreSQL gespeichert werden")
			return
		}

		// JWT bleibt serverseitig im Web-BFF und wird NICHT an den Browser ausgeliefert
		delete(payload, "token")
		payload["auth_mode"] = "httponly-cookie"

		setNoStoreHeaders(w, "Cookie")
		b.setSessionCookie(w, sessionID, expiresAt)
		writeJSON(w, status, payload)
	}
}

func (b *WebBFF) handleLogout(w http.ResponseWriter, r *http.Request) {
	cookie, err := r.Cookie(sessionCookieName)
	if err == nil && cookie.Value != "" {
		var accessToken string
		qErr := b.pool.QueryRow(
			r.Context(),
			`UPDATE web_bff_sessions
			 SET revoked_at = NOW()
			 WHERE session_id = $1 AND revoked_at IS NULL
			 RETURNING access_token`,
			cookie.Value,
		).Scan(&accessToken)

		if qErr == nil && accessToken != "" {
			_, _, _ = b.forwardToCore(r.Context(), http.MethodPost, "/api/auth/logout", nil, accessToken, r.UserAgent())
		}
	}

	setNoStoreHeaders(w, "Cookie")
	b.clearSessionCookie(w)
	writeJSON(w, http.StatusOK, map[string]string{"status": "abgemeldet"})
}

func (b *WebBFF) handleLogoutAll(w http.ResponseWriter, r *http.Request) {
	cookie, err := r.Cookie(sessionCookieName)
	if err == nil && strings.TrimSpace(cookie.Value) != "" {
		var accessToken string
		var userID *int64
		qErr := b.pool.QueryRow(
			r.Context(),
			`SELECT access_token, user_id
			 FROM web_bff_sessions
			 WHERE session_id = $1 AND revoked_at IS NULL`,
			cookie.Value,
		).Scan(&accessToken, &userID)

		if qErr == nil && accessToken != "" {
			_, _, _ = b.forwardToCore(r.Context(), http.MethodPost, "/api/auth/logout-all", nil, accessToken, r.UserAgent())
			if userID != nil && *userID > 0 {
				_, _ = b.pool.Exec(
					r.Context(),
					`UPDATE web_bff_sessions SET revoked_at = NOW() WHERE user_id = $1 AND revoked_at IS NULL`,
					*userID,
				)
			}
		}
		_, _ = b.pool.Exec(
			r.Context(),
			`UPDATE web_bff_sessions SET revoked_at = NOW() WHERE session_id = $1 AND revoked_at IS NULL`,
			cookie.Value,
		)
	}

	setNoStoreHeaders(w, "Cookie")
	b.clearSessionCookie(w)
	writeJSON(w, http.StatusOK, map[string]string{"status": "alle_abgemeldet"})
}

func (b *WebBFF) handleWebSocket(w http.ResponseWriter, r *http.Request) {
	accessToken, _, ok := b.resolveSessionToken(r)
	if !ok {
		b.clearSessionCookie(w)
		writeError(w, http.StatusUnauthorized, "Nicht angemeldet oder Web-Sitzung abgelaufen")
		return
	}

	r.Header.Set("Authorization", "Bearer "+accessToken)
	b.wsProxy.ServeHTTP(w, r)
}

func (b *WebBFF) handleProtectedProxy(corePath string, enrichDashboard bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		setNoStoreHeaders(w, "Cookie")

		accessToken, sessionID, ok := b.resolveSessionToken(r)
		if !ok {
			b.clearSessionCookie(w)
			writeError(w, http.StatusUnauthorized, "Nicht angemeldet oder Web-Sitzung abgelaufen")
			return
		}

		var body []byte
		if r.Method == http.MethodPut || r.Method == http.MethodPost || r.Method == http.MethodPatch {
			var err error
			body, err = readBody(r)
			if err != nil {
				writeError(w, http.StatusBadRequest, "Anfrage zu groß oder ungültig")
				return
			}
		}

		targetPath := corePath
		if targetPath == "" {
			targetPath = r.URL.Path
		}

		status, respBody, err := b.forwardToCore(r.Context(), r.Method, targetPath, body, accessToken, r.UserAgent())
		if err != nil {
			writeError(w, http.StatusBadGateway, "Core-Backend nicht erreichbar")
			return
		}

		if status == http.StatusUnauthorized {
			_, _ = b.pool.Exec(r.Context(), `UPDATE web_bff_sessions SET revoked_at = NOW() WHERE session_id = $1`, sessionID)
			b.clearSessionCookie(w)
			writeRawJSON(w, status, respBody)
			return
		}

		if enrichDashboard && status == http.StatusOK {
			var data map[string]any
			if err := json.Unmarshal(respBody, &data); err == nil {
				if activities, ok := data["activities"].([]any); ok {
					bffItem := map[string]any{
						"id":        "act-bff-web",
						"title":     "Web-BFF aktiv (HttpOnly Cookie)",
						"subtitle":  "JWT liegt geschützt serverseitig – Browser nutzt nur ein HttpOnly Session-Cookie",
						"timestamp": "Aktiv",
						"status":    "success",
					}
					data["activities"] = append([]any{bffItem}, activities...)
				}
				writeJSON(w, http.StatusOK, data)
				return
			}
		}

		writeRawJSON(w, status, respBody)
	}
}

func (b *WebBFF) resolveSessionToken(r *http.Request) (string, string, bool) {
	cookie, err := r.Cookie(sessionCookieName)
	if err != nil || strings.TrimSpace(cookie.Value) == "" {
		return "", "", false
	}

	var accessToken string
	err = b.pool.QueryRow(
		r.Context(),
		`SELECT access_token
		 FROM web_bff_sessions
		 WHERE session_id = $1
		   AND revoked_at IS NULL
		   AND expires_at > NOW()`,
		cookie.Value,
	).Scan(&accessToken)
	if err != nil {
		if !errors.Is(err, pgx.ErrNoRows) {
			log.Printf("Fehler beim Lesen der Web-BFF-Sitzung: %v", err)
		}
		return "", "", false
	}

	return accessToken, cookie.Value, true
}

func (b *WebBFF) forwardToCore(
	ctx context.Context,
	method string,
	corePath string,
	body []byte,
	bearerToken string,
	userAgent string,
) (int, []byte, error) {
	var bodyReader io.Reader
	if len(body) > 0 {
		bodyReader = bytes.NewReader(body)
	}

	req, err := http.NewRequestWithContext(ctx, method, b.cfg.CoreBackendURL+corePath, bodyReader)
	if err != nil {
		return 0, nil, err
	}
	req.Header.Set("Content-Type", "application/json; charset=utf-8")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("X-BFF-Client", "web")
	if userAgent != "" {
		req.Header.Set("User-Agent", userAgent)
	}
	if bearerToken != "" {
		req.Header.Set("Authorization", "Bearer "+bearerToken)
	}

	resp, err := b.client.Do(req)
	if err != nil {
		return 0, nil, err
	}
	defer resp.Body.Close()

	respBody, err := io.ReadAll(io.LimitReader(resp.Body, maxBodyBytes))
	if err != nil {
		return 0, nil, err
	}
	return resp.StatusCode, respBody, nil
}

func (b *WebBFF) setSessionCookie(w http.ResponseWriter, sessionID string, expiresAt time.Time) {
	http.SetCookie(w, &http.Cookie{
		Name:     sessionCookieName,
		Value:    sessionID,
		Path:     "/",
		Expires:  expiresAt,
		MaxAge:   b.cfg.SessionExpiryHours * 3600,
		HttpOnly: true,
		Secure:   b.cfg.CookieSecure,
		SameSite: http.SameSiteLaxMode,
	})
}

func (b *WebBFF) clearSessionCookie(w http.ResponseWriter) {
	http.SetCookie(w, &http.Cookie{
		Name:     sessionCookieName,
		Value:    "",
		Path:     "/",
		Expires:  time.Unix(0, 0),
		MaxAge:   -1,
		HttpOnly: true,
		Secure:   b.cfg.CookieSecure,
		SameSite: http.SameSiteLaxMode,
	})
}

func generateSessionID() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("zufällige session-id fehlgeschlagen: %w", err)
	}
	return hex.EncodeToString(buf), nil
}

func readBody(r *http.Request) ([]byte, error) {
	defer r.Body.Close()
	return io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
}

func writeJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}

func writeRawJSON(w http.ResponseWriter, status int, raw []byte) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(raw)
}

func setNoStoreHeaders(w http.ResponseWriter, vary string) {
	w.Header().Set("Cache-Control", "no-store, no-cache, must-revalidate, private")
	w.Header().Set("Pragma", "no-cache")
	if vary != "" {
		w.Header().Add("Vary", vary)
	}
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

func corsMiddleware(allowedOrigins string) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			origin := r.Header.Get("Origin")
			if origin != "" && isOriginAllowed(allowedOrigins, origin) {
				w.Header().Set("Access-Control-Allow-Origin", origin)
				w.Header().Set("Access-Control-Allow-Credentials", "true")
				w.Header().Set("Vary", "Origin")
			}

			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Accept")
			w.Header().Set("Access-Control-Max-Age", "86400")

			if r.Method == http.MethodOptions {
				w.WriteHeader(http.StatusNoContent)
				return
			}

			next.ServeHTTP(w, r)
		})
	}
}

func isOriginAllowed(allowed, target string) bool {
	if strings.TrimSpace(allowed) == "*" {
		return true
	}
	for _, part := range strings.Split(allowed, ",") {
		if strings.TrimSpace(part) == target {
			return true
		}
	}
	return false
}

func logMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		log.Printf("[WEB-BFF] %s %s (%s)", r.Method, r.URL.Path, time.Since(start).Round(time.Millisecond))
	})
}
