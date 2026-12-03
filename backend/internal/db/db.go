// Package db verwaltet die PostgreSQL-Verbindung, das Datenbankschema und die Initialdaten.
package db

import (
	"context"
	"errors"
	"fmt"
	"log"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/crypto/bcrypt"
)

// Connect baut einen PostgreSQL-Connection-Pool auf und prüft die Erreichbarkeit per Ping.
// Beim Container-Start wartet die Funktion bis zu 15 Mal (je 2 Sekunden Pause), bis PostgreSQL bereit ist.
func Connect(ctx context.Context, databaseURL string) (*pgxpool.Pool, error) {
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

		log.Printf("Warte auf PostgreSQL (Versuch %d/15): %v", attempt, err)
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(2 * time.Second):
		}
	}

	return nil, fmt.Errorf("konnte keine Verbindung zur Datenbank herstellen: %w", err)
}

// Migrate legt alle benötigten Tabellen und Indizes (users, user_sessions, projects, user_activities)
// idempotent an und ergänzt fehlende Spalten bei bestehenden Datenbanken.
// Zusätzlich wird einmalig das Demo-Konto (demo@example.com) samt Beispielprojekten initialisiert.
func Migrate(ctx context.Context, pool *pgxpool.Pool) error {
	schema := `
	CREATE TABLE IF NOT EXISTS users (
		id BIGSERIAL PRIMARY KEY,
		name TEXT NOT NULL,
		email TEXT NOT NULL UNIQUE,
		password_hash TEXT NOT NULL,
		role TEXT NOT NULL DEFAULT 'Mitglied',
		avatar_data TEXT NOT NULL DEFAULT '',
		phone TEXT NOT NULL DEFAULT '',
		birth_date TEXT NOT NULL DEFAULT '',
		company TEXT NOT NULL DEFAULT '',
		address TEXT NOT NULL DEFAULT '',
		postal_code TEXT NOT NULL DEFAULT '',
		city TEXT NOT NULL DEFAULT '',
		bio TEXT NOT NULL DEFAULT '',
		created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
		last_login_at TIMESTAMPTZ
	);
	ALTER TABLE users ADD COLUMN IF NOT EXISTS last_login_at TIMESTAMPTZ;
	ALTER TABLE users ADD COLUMN IF NOT EXISTS avatar_data TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN IF NOT EXISTS phone TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN IF NOT EXISTS birth_date TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN IF NOT EXISTS company TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN IF NOT EXISTS address TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN IF NOT EXISTS postal_code TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN IF NOT EXISTS city TEXT NOT NULL DEFAULT '';
	ALTER TABLE users ADD COLUMN IF NOT EXISTS bio TEXT NOT NULL DEFAULT '';
	CREATE INDEX IF NOT EXISTS idx_users_email ON users (email);

	CREATE TABLE IF NOT EXISTS user_sessions (
		id BIGSERIAL PRIMARY KEY,
		user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
		token_hash TEXT NOT NULL UNIQUE,
		user_agent TEXT NOT NULL DEFAULT '',
		created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
		expires_at TIMESTAMPTZ NOT NULL,
		revoked_at TIMESTAMPTZ
	);
	CREATE INDEX IF NOT EXISTS idx_user_sessions_user_id ON user_sessions (user_id);
	CREATE INDEX IF NOT EXISTS idx_user_sessions_token_hash ON user_sessions (token_hash);

	CREATE TABLE IF NOT EXISTS projects (
		id BIGSERIAL PRIMARY KEY,
		user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
		name TEXT NOT NULL,
		description TEXT NOT NULL DEFAULT '',
		status TEXT NOT NULL DEFAULT 'Aktiv',
		progress DOUBLE PRECISION NOT NULL DEFAULT 0.0,
		platform TEXT NOT NULL DEFAULT 'Web & Android',
		open_tasks INT NOT NULL DEFAULT 0,
		created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
		updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
	);
	CREATE INDEX IF NOT EXISTS idx_projects_user_id ON projects (user_id);

	CREATE TABLE IF NOT EXISTS user_activities (
		id BIGSERIAL PRIMARY KEY,
		user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
		title TEXT NOT NULL,
		subtitle TEXT NOT NULL DEFAULT '',
		status TEXT NOT NULL DEFAULT 'info',
		created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
	);
	CREATE INDEX IF NOT EXISTS idx_user_activities_user_id_created ON user_activities (user_id, created_at DESC);
	`

	if _, err := pool.Exec(ctx, schema); err != nil {
		return fmt.Errorf("datenbank-migration fehlgeschlagen: %w", err)
	}

	// Demo-Benutzer anlegen, falls noch nicht vorhanden
	var demoUserID int64
	err := pool.QueryRow(ctx, `SELECT id FROM users WHERE email = $1`, "demo@example.com").Scan(&demoUserID)
	if errors.Is(err, pgx.ErrNoRows) {
		hash, hashErr := bcrypt.GenerateFromPassword([]byte("Demo1234!"), bcrypt.DefaultCost)
		if hashErr != nil {
			return fmt.Errorf("fehler beim hashen des demo-passworts: %w", hashErr)
		}

		err = pool.QueryRow(
			ctx,
			`INSERT INTO users (name, email, password_hash, role) VALUES ($1, $2, $3, $4) RETURNING id`,
			"Max Mustermann",
			"demo@example.com",
			string(hash),
			"Administrator",
		).Scan(&demoUserID)
		if err != nil {
			return fmt.Errorf("fehler beim anlegen des demo-benutzers: %w", err)
		}
		log.Println("Demo-Benutzer erstellt: demo@example.com / Demo1234!")
	} else if err != nil {
		return fmt.Errorf("fehler beim prüfen des demo-benutzers: %w", err)
	}

	// Demo-Projekte und -Aktivitäten ausschließlich für demo@example.com anlegen (falls leer)
	var demoProjectCount int64
	if err := pool.QueryRow(ctx, `SELECT COUNT(*) FROM projects WHERE user_id = $1`, demoUserID).Scan(&demoProjectCount); err != nil {
		return fmt.Errorf("fehler beim prüfen der demo-projekte: %w", err)
	}
	if demoProjectCount == 0 {
		demoProjects := []struct {
			name        string
			description string
			status      string
			progress    float64
			platform    string
			openTasks   int
		}{
			{"Golang Auth API", "REST-Endpunkte für Registrierung, Login, JWT & PostgreSQL.", "Aktiv", 0.92, "Backend · Go", 2},
			{"Flutter Web Portal", "Responsive Dashboard mit einklappbarer Seitennavigation.", "Aktiv", 0.85, "Web · Nginx", 3},
			{"Flutter Android App", "Mobile App mit Navigation Drawer & nativer Darstellung.", "Aktiv", 0.80, "Android · APK", 4},
			{"Docker Orchestrierung", "Multi-Stage Container für Postgres, Go API & Flutter Web.", "Abgeschlossen", 1.0, "DevOps · Docker", 0},
			{"Push-Benachrichtigungen", "Geplante Echtzeit-Benachrichtigungen für Mobilgeräte.", "Geplant", 0.20, "Android & Web", 5},
		}
		for _, p := range demoProjects {
			if _, err := pool.Exec(
				ctx,
				`INSERT INTO projects (user_id, name, description, status, progress, platform, open_tasks)
				 VALUES ($1, $2, $3, $4, $5, $6, $7)`,
				demoUserID, p.name, p.description, p.status, p.progress, p.platform, p.openTasks,
			); err != nil {
				return fmt.Errorf("fehler beim anlegen der demo-projekte: %w", err)
			}
		}
	}

	var demoActivityCount int64
	if err := pool.QueryRow(ctx, `SELECT COUNT(*) FROM user_activities WHERE user_id = $1`, demoUserID).Scan(&demoActivityCount); err != nil {
		return fmt.Errorf("fehler beim prüfen der demo-aktivitäten: %w", err)
	}
	if demoActivityCount == 0 {
		if _, err := pool.Exec(
			ctx,
			`INSERT INTO user_activities (user_id, title, subtitle, status)
			 VALUES ($1, $2, $3, $4)`,
			demoUserID,
			"Demo-Workspace initialisiert",
			"Isolierter Mandantenbereich für demo@example.com mit Beispielprojekten eingerichtet",
			"success",
		); err != nil {
			return fmt.Errorf("fehler beim anlegen der demo-aktivität: %w", err)
		}
	}

	return nil
}
