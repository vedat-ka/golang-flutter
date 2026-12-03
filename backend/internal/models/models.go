// Package models definiert die Datenstrukturen (DTOs) für Datenbankabfragen sowie JSON-Requests und -Responses.
package models

import "time"

// User repräsentiert ein Benutzerkonto inklusive Profildaten und Base64-Profilbild.
// Das Feld PasswordHash wird per `json:"-"` niemals in API-Antworten serialisiert.
type User struct {
	ID           int64      `json:"id"`
	Name         string     `json:"name"`
	Email        string     `json:"email"`
	PasswordHash string     `json:"-"`
	Role         string     `json:"role"`
	AvatarData   string     `json:"avatar_data"`
	Phone        string     `json:"phone"`
	BirthDate    string     `json:"birth_date"`
	Company      string     `json:"company"`
	Address      string     `json:"address"`
	PostalCode   string     `json:"postal_code"`
	City         string     `json:"city"`
	Bio          string     `json:"bio"`
	CreatedAt    time.Time  `json:"created_at"`
	LastLoginAt  *time.Time `json:"last_login_at,omitempty"`
}

// RegisterRequest beschreibt die Eingabedaten für POST /api/auth/register.
type RegisterRequest struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Password string `json:"password"`
}

// LoginRequest beschreibt die Anmeldedaten für POST /api/auth/login.
type LoginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

// UpdateProfileRequest enthält die editierbaren Profilfelder für PUT /api/auth/me.
// AvatarData ist ein Pointer, damit zwischen "nicht mitgesendet" (nil) und "Bild löschen" ("") unterschieden werden kann.
type UpdateProfileRequest struct {
	Name       string  `json:"name"`
	Phone      string  `json:"phone"`
	BirthDate  string  `json:"birth_date"`
	Company    string  `json:"company"`
	Address    string  `json:"address"`
	PostalCode string  `json:"postal_code"`
	City       string  `json:"city"`
	Bio        string  `json:"bio"`
	AvatarData *string `json:"avatar_data,omitempty"`
}

// AuthResponse ist die Antwort nach erfolgreicher Registrierung oder Anmeldung mit JWT und Benutzerdaten.
type AuthResponse struct {
	Token string `json:"token"`
	User  User   `json:"user"`
}

// DashboardStat repräsentiert eine einzelne KPI-Kachel in der Dashboard-Übersicht.
type DashboardStat struct {
	Label  string `json:"label"`
	Value  string `json:"value"`
	Change string `json:"change"`
	Icon   string `json:"icon"`
}

// ActivityItem repräsentiert einen Eintrag in der Aktivitätenliste des Benutzers.
type ActivityItem struct {
	ID        string `json:"id"`
	Title     string `json:"title"`
	Subtitle  string `json:"subtitle"`
	Timestamp string `json:"timestamp"`
	Status    string `json:"status"`
}

// Project repräsentiert ein mandantenisoliertes Projekt eines Benutzers.
type Project struct {
	ID          int64     `json:"id"`
	Name        string    `json:"name"`
	Description string    `json:"description"`
	Status      string    `json:"status"`
	Progress    float64   `json:"progress"`
	Platform    string    `json:"platform"`
	OpenTasks   int       `json:"open_tasks"`
	CreatedAt   time.Time `json:"created_at"`
	UpdatedAt   time.Time `json:"updated_at"`
}

// ProjectRequest beschreibt die Eingabedaten zum Erstellen oder Aktualisieren eines Projekts.
type ProjectRequest struct {
	Name        string  `json:"name"`
	Description string  `json:"description"`
	Status      string  `json:"status"`
	Progress    float64 `json:"progress"`
	Platform    string  `json:"platform"`
	OpenTasks   int     `json:"open_tasks"`
}

// DashboardResponse fasst Benutzerprofil, mandantenspezifische Kennzahlen und Aktivitäten für GET /api/dashboard zusammen.
type DashboardResponse struct {
	TenantEmail string          `json:"tenant_email"`
	User        User            `json:"user"`
	Stats       []DashboardStat `json:"stats"`
	Activities  []ActivityItem  `json:"activities"`
}
