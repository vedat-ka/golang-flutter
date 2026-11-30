package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"golang-flutter-backend/internal/auth"
	"golang-flutter-backend/internal/config"
	"golang-flutter-backend/internal/db"
	"golang-flutter-backend/internal/handlers"
	"golang-flutter-backend/internal/middleware"
	"golang-flutter-backend/internal/realtime"
)

func main() {
	cfg := config.Load()

	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()

	pool, err := db.Connect(ctx, cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("Datenbankverbindung fehlgeschlagen: %v", err)
	}
	defer pool.Close()

	if err := db.Migrate(ctx, pool); err != nil {
		log.Fatalf("Datenbankmigration fehlgeschlagen: %v", err)
	}

	tokens := auth.NewTokenManager(cfg.JWTSecret, cfg.JWTExpiryHours)
	hub := realtime.NewHub()
	h := handlers.New(pool, tokens, hub)
	authMiddleware := middleware.Auth(tokens, pool)

	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", h.Health)
	mux.HandleFunc("POST /api/auth/register", h.Register)
	mux.HandleFunc("POST /api/auth/login", h.Login)
	mux.Handle("POST /api/auth/logout", authMiddleware(http.HandlerFunc(h.Logout)))
	mux.Handle("POST /api/auth/logout-all", authMiddleware(http.HandlerFunc(h.LogoutAll)))
	mux.Handle("GET /api/ws", authMiddleware(http.HandlerFunc(h.WebSocket)))
	mux.Handle("GET /api/auth/me", authMiddleware(http.HandlerFunc(h.Me)))
	mux.Handle("PUT /api/auth/me", authMiddleware(http.HandlerFunc(h.UpdateProfile)))
	mux.Handle("GET /api/dashboard", authMiddleware(http.HandlerFunc(h.Dashboard)))
	mux.Handle("GET /api/projects", authMiddleware(http.HandlerFunc(h.ListProjects)))
	mux.Handle("POST /api/projects", authMiddleware(http.HandlerFunc(h.CreateProject)))
	mux.Handle("PUT /api/projects/{id}", authMiddleware(http.HandlerFunc(h.UpdateProject)))
	mux.Handle("DELETE /api/projects/{id}", authMiddleware(http.HandlerFunc(h.DeleteProject)))

	handler := middleware.Logger(middleware.CORS(cfg.CORSOrigins)(mux))

	server := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	go func() {
		log.Printf("Go Backend gestartet auf Port %s", cfg.Port)
		if err := server.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("HTTP-Server-Fehler: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	<-stop

	log.Println("Server wird sauber heruntergefahren...")
	shutdownCtx, shutdownCancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer shutdownCancel()
	if err := server.Shutdown(shutdownCtx); err != nil {
		log.Printf("Fehler beim Herunterfahren: %v", err)
	}
}
