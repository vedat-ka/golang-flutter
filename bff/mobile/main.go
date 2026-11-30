package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

const maxBodyBytes = 4 << 20 // 4 MB

type MobileBFF struct {
	port           string
	coreBackendURL string
	client         *http.Client
	wsProxy        *httputil.ReverseProxy
}

func main() {
	coreBackendURL := strings.TrimRight(getEnv("CORE_BACKEND_URL", "http://backend:8080"), "/")
	coreURL, err := url.Parse(coreBackendURL)
	if err != nil {
		log.Fatalf("Ungültige CORE_BACKEND_URL: %v", err)
	}
	wsProxy := httputil.NewSingleHostReverseProxy(coreURL)
	origDirector := wsProxy.Director
	wsProxy.Director = func(req *http.Request) {
		origDirector(req)
		req.Host = coreURL.Host
		req.Header.Set("X-BFF-Client", "android")
	}

	bff := &MobileBFF{
		port:           getEnv("PORT", "8082"),
		coreBackendURL: coreBackendURL,
		client:         &http.Client{Timeout: 15 * time.Second},
		wsProxy:        wsProxy,
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", bff.handleHealth)
	mux.HandleFunc("POST /api/auth/login", bff.proxy("/api/auth/login", false))
	mux.HandleFunc("POST /api/auth/register", bff.proxy("/api/auth/register", false))
	mux.HandleFunc("POST /api/auth/logout", bff.proxy("/api/auth/logout", false))
	mux.HandleFunc("POST /api/auth/logout-all", bff.proxy("/api/auth/logout-all", false))
	mux.HandleFunc("GET /api/ws", bff.handleWebSocket)
	mux.HandleFunc("GET /api/auth/me", bff.proxy("/api/auth/me", false))
	mux.HandleFunc("PUT /api/auth/me", bff.proxy("/api/auth/me", false))
	mux.HandleFunc("GET /api/dashboard", bff.proxy("/api/dashboard", true))
	mux.HandleFunc("GET /api/projects", bff.proxy("", false))
	mux.HandleFunc("POST /api/projects", bff.proxy("", false))
	mux.HandleFunc("PUT /api/projects/{id}", bff.proxy("", false))
	mux.HandleFunc("DELETE /api/projects/{id}", bff.proxy("", false))

	server := &http.Server{
		Addr:              ":" + bff.port,
		Handler:           logMiddleware(corsMiddleware(mux)),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	go func() {
		log.Printf("Mobile-BFF gestartet auf Port %s (Core=%s)", bff.port, bff.coreBackendURL)
		if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("Mobile-BFF Server-Fehler: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	<-stop

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = server.Shutdown(ctx)
}

func (b *MobileBFF) handleHealth(w http.ResponseWriter, r *http.Request) {
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, b.coreBackendURL+"/api/health", nil)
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
		"status":       "ok",
		"service":      "mobile-bff",
		"auth_mode":    "bearer-token",
		"core_backend": "ok",
		"timestamp":    time.Now().UTC().Format(time.RFC3339),
	})
}

func (b *MobileBFF) handleWebSocket(w http.ResponseWriter, r *http.Request) {
	b.wsProxy.ServeHTTP(w, r)
}

func (b *MobileBFF) proxy(corePath string, compactDashboard bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store, no-cache, must-revalidate, private")
		w.Header().Set("Pragma", "no-cache")
		w.Header().Add("Vary", "Authorization")

		var body []byte
		if r.Method == http.MethodPost || r.Method == http.MethodPut || r.Method == http.MethodPatch {
			defer r.Body.Close()
			var err error
			body, err = io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
			if err != nil {
				writeError(w, http.StatusBadRequest, "Anfrage ungültig oder zu groß")
				return
			}
		}

		var reader io.Reader
		if len(body) > 0 {
			reader = bytes.NewReader(body)
		}

		targetPath := corePath
		if targetPath == "" {
			targetPath = r.URL.Path
		}

		req, err := http.NewRequestWithContext(r.Context(), r.Method, b.coreBackendURL+targetPath, reader)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "Weiterleitung fehlgeschlagen")
			return
		}
		req.Header.Set("Content-Type", "application/json; charset=utf-8")
		req.Header.Set("Accept", "application/json")
		req.Header.Set("X-BFF-Client", "android")
		if authHeader := r.Header.Get("Authorization"); authHeader != "" {
			req.Header.Set("Authorization", authHeader)
		}
		if ua := r.UserAgent(); ua != "" {
			req.Header.Set("User-Agent", ua)
		}

		resp, err := b.client.Do(req)
		if err != nil {
			writeError(w, http.StatusBadGateway, "Core-Backend nicht erreichbar")
			return
		}
		defer resp.Body.Close()

		respBody, err := io.ReadAll(io.LimitReader(resp.Body, maxBodyBytes))
		if err != nil {
			writeError(w, http.StatusBadGateway, "Antwort konnte nicht gelesen werden")
			return
		}

		if compactDashboard && resp.StatusCode == http.StatusOK {
			var data map[string]any
			if err := json.Unmarshal(respBody, &data); err == nil {
				if activities, ok := data["activities"].([]any); ok {
					mobileItem := map[string]any{
						"id":        "act-bff-mobile",
						"title":     "Mobile-BFF verbunden",
						"subtitle":  "Optimierte Android-Route mit Bearer-Token über Mobile-BFF",
						"timestamp": "Aktiv",
						"status":    "success",
					}
					// Schlankes mobiles Feed (max. 4 Einträge)
					combined := append([]any{mobileItem}, activities...)
					if len(combined) > 4 {
						combined = combined[:4]
					}
					data["activities"] = combined
				}
				writeJSON(w, http.StatusOK, data)
				return
			}
		}

		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(resp.StatusCode)
		_, _ = w.Write(respBody)
	}
}

func getEnv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func writeJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}

func writeError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

func corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type, Accept")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func logMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		log.Printf("[MOBILE-BFF] %s %s (%s)", r.Method, r.URL.Path, time.Since(start).Round(time.Millisecond))
	})
}
