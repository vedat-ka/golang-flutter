// Package config lädt die Laufzeitkonfiguration des Backends aus Umgebungsvariablen.
package config

import (
	"os"
	"strconv"
)

// Config bündelt alle zentralen Server-, Datenbank-, JWT- und CORS-Einstellungen.
type Config struct {
	Port           string
	DatabaseURL    string
	JWTSecret      string
	JWTExpiryHours int
	CORSOrigins    string
}

// Load liest alle Konfigurationswerte aus den Umgebungsvariablen aus
// und fällt bei fehlenden oder ungültigen Werten auf sichere Standardwerte zurück.
func Load() *Config {
	expiryHours, err := strconv.Atoi(getEnv("JWT_EXPIRY_HOURS", "24"))
	if err != nil || expiryHours <= 0 {
		expiryHours = 24
	}

	return &Config{
		Port:           getEnv("PORT", "8080"),
		DatabaseURL:    getEnv("DATABASE_URL", "postgres://appuser:apppassword@localhost:5432/appdb?sslmode=disable"),
		JWTSecret:      getEnv("JWT_SECRET", "change-me-in-production-super-secret-key"),
		JWTExpiryHours: expiryHours,
		CORSOrigins:    getEnv("CORS_ORIGINS", "*"),
	}
}

// getEnv liefert den Wert der Umgebungsvariable key oder fallback, falls diese leer/nicht gesetzt ist.
func getEnv(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}
