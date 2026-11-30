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

type contextKey string

const (
	UserIDKey    contextKey = "user_id"
	UserEmailKey contextKey = "user_email"
	TokenHashKey contextKey = "token_hash"
)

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

func containsOrigin(allowed, target string) bool {
	for _, part := range strings.Split(allowed, ",") {
		if strings.TrimSpace(part) == target {
			return true
		}
	}
	return false
}

func Logger(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		log.Printf("%s %s (%s)", r.Method, r.URL.Path, time.Since(start).Round(time.Millisecond))
	})
}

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

func UserIDFromContext(ctx context.Context) (int64, bool) {
	id, ok := ctx.Value(UserIDKey).(int64)
	return id, ok
}

func UserEmailFromContext(ctx context.Context) (string, bool) {
	email, ok := ctx.Value(UserEmailKey).(string)
	return email, ok
}

func TokenHashFromContext(ctx context.Context) (string, bool) {
	hash, ok := ctx.Value(TokenHashKey).(string)
	return hash, ok
}

func writeJSONError(w http.ResponseWriter, status int, msg string) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": msg})
}
