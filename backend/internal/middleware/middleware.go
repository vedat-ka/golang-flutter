// Package middleware stellt HTTP-Middlewares für CORS, Request-Logging und Authentifizierung bereit.
package middleware

import (
	"context"
	"encoding/json"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"golang-flutter-backend/internal/auth"
)

// contextKey ist ein eigener Typ für Schlüssel im request.Context, um Kollisionen mit anderen Paketen zu vermeiden.
type contextKey string

const (
	// UserIDKey speichert die verifizierte Benutzer-ID im Request-Context.
	UserIDKey contextKey = "user_id"
	// UserEmailKey speichert die normalisierte E-Mail-Adresse des angemeldeten Benutzers im Request-Context.
	UserEmailKey contextKey = "user_email"
	// TokenHashKey speichert den SHA-256-Hash des aktuellen Sitzungstokens im Request-Context.
	TokenHashKey contextKey = "token_hash"
)

// CORS setzt die Cross-Origin-Header für erlaubte Origins (kommagetrennt oder "*")
// und beantwortet OPTIONS-Preflight-Anfragen direkt mit HTTP 204.
func CORS(allowedOrigins string) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			origin := r.Header.Get("Origin")
			if allowedOrigins == "*" {
				w.Header().Set("Access-Control-Allow-Origin", "*")
			} else if origin != "" && containsOrigin(allowedOrigins, origin) {
				w.Header().Set("Access-Control-Allow-Origin", origin)
				w.Header().Set("Vary", "Origin")
			}

			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
			w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type, Accept")
			w.Header().Set("Access-Control-Max-Age", "86400")

			if r.Method == http.MethodOptions {
				w.WriteHeader(http.StatusNoContent)
				return
			}

			next.ServeHTTP(w, r)
		})
	}
}

// containsOrigin prüft, ob target exakt in der kommagetrennten Liste allowed enthalten ist.
func containsOrigin(allowed, target string) bool {
	for _, part := range strings.Split(allowed, ",") {
		if strings.TrimSpace(part) == target {
			return true
		}
	}
	return false
}

// Logger protokolliert jede HTTP-Anfrage mit Methode, Pfad und Ausführungsdauer.
func Logger(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		log.Printf("%s %s (%s)", r.Method, r.URL.Path, time.Since(start).Round(time.Millisecond))
	})
}

// Auth prüft bei geschützten Endpunkten das Bearer-JWT aus dem Authorization-Header
// und verifiziert zusätzlich in PostgreSQL (user_sessions + users), dass die Sitzung aktiv,
// nicht widerrufen, nicht abgelaufen und fest an die E-Mail-Adresse des Benutzers gebunden ist.
// Bei Erfolg setzt die Middleware No-Cache-Header und hinterlegt UserID, UserEmail und TokenHash im Context.
func Auth(tokens *auth.TokenManager, pool *pgxpool.Pool) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			header := r.Header.Get("Authorization")
			if header == "" || !strings.HasPrefix(header, "Bearer ") {
				writeJSONError(w, http.StatusUnauthorized, "Authentifizierung erforderlich")
				return
			}

			tokenStr := strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
			claims, err := tokens.Validate(tokenStr)
			if err != nil {
				writeJSONError(w, http.StatusUnauthorized, "Sitzung abgelaufen oder ungültiges Token")
				return
			}

			tokenHash := auth.HashToken(tokenStr)
			var active bool
			err = pool.QueryRow(
				r.Context(),
				`SELECT EXISTS(
					SELECT 1
					FROM user_sessions s
					JOIN users u ON u.id = s.user_id
					WHERE s.user_id = $1
					  AND LOWER(u.email) = LOWER($2)
					  AND s.token_hash = $3
					  AND s.revoked_at IS NULL
					  AND s.expires_at > NOW()
				)`,
				claims.UserID, claims.Email, tokenHash,
			).Scan(&active)
			if err != nil {
				writeJSONError(w, http.StatusInternalServerError, "Sitzung konnte nicht in PostgreSQL geprüft werden")
				return
			}
			if !active {
				writeJSONError(w, http.StatusUnauthorized, "Sitzung wurde abgemeldet oder ist abgelaufen")
				return
			}

			// Verhindert Caching von mandantenbezogenen Antworten in Browsern/Proxies
			w.Header().Set("Cache-Control", "no-store, no-cache, must-revalidate, private")
			w.Header().Set("Pragma", "no-cache")
			w.Header().Add("Vary", "Authorization")

			ctx := context.WithValue(r.Context(), UserIDKey, claims.UserID)
			ctx = context.WithValue(ctx, UserEmailKey, strings.ToLower(strings.TrimSpace(claims.Email)))
			ctx = context.WithValue(ctx, TokenHashKey, tokenHash)
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}

// UserIDFromContext liest die von der Auth-Middleware gesetzte Benutzer-ID aus dem Context.
func UserIDFromContext(ctx context.Context) (int64, bool) {
	id, ok := ctx.Value(UserIDKey).(int64)
	return id, ok
}

// UserEmailFromContext liest die von der Auth-Middleware gesetzte Benutzer-E-Mail aus dem Context.
func UserEmailFromContext(ctx context.Context) (string, bool) {
	email, ok := ctx.Value(UserEmailKey).(string)
	return email, ok
}

// TokenHashFromContext liest den SHA-256-Hash des aktuellen Sitzungstokens aus dem Context.
func TokenHashFromContext(ctx context.Context) (string, bool) {
	hash, ok := ctx.Value(TokenHashKey).(string)
	return hash, ok
}

// writeJSONError schreibt eine einheitliche JSON-Fehlermeldung ({"error": msg}) mit dem HTTP-Statuscode.
func writeJSONError(w http.ResponseWriter, status int, msg string) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": msg})
}
