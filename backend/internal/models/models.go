package models

import "time"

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

type RegisterRequest struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Password string `json:"password"`
}

type LoginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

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

type AuthResponse struct {
	Token string `json:"token"`
	User  User   `json:"user"`
}

type DashboardStat struct {
	Label  string `json:"label"`
	Value  string `json:"value"`
	Change string `json:"change"`
	Icon   string `json:"icon"`
}

type ActivityItem struct {
	ID        string `json:"id"`
	Title     string `json:"title"`
	Subtitle  string `json:"subtitle"`
	Timestamp string `json:"timestamp"`
	Status    string `json:"status"`
}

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

type ProjectRequest struct {
	Name        string  `json:"name"`
	Description string  `json:"description"`
	Status      string  `json:"status"`
	Progress    float64 `json:"progress"`
	Platform    string  `json:"platform"`
	OpenTasks   int     `json:"open_tasks"`
}

type DashboardResponse struct {
	TenantEmail string          `json:"tenant_email"`
	User        User            `json:"user"`
	Stats       []DashboardStat `json:"stats"`
	Activities  []ActivityItem  `json:"activities"`
}
