// Package auth kapselt die Erstellung, Prüfung und das Hashing von JWT-Zugriffstokens.
package auth

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

// Claims enthält die benutzerspezifischen JWT-Nutzdaten (Benutzer-ID und E-Mail)
// sowie die Standard-JWT-Felder wie Ausstellungszeitpunkt, Ablaufdatum und eindeutige Token-ID (jti).
type Claims struct {
	UserID int64  `json:"user_id"`
	Email  string `json:"email"`
	jwt.RegisteredClaims
}

// TokenManager verwaltet das Signieren und Validieren von HS256-JWTs
// mit einem gemeinsamen Geheimnis und konfigurierbarer Gültigkeitsdauer.
type TokenManager struct {
	secret      []byte
	expiryHours int
}

// NewTokenManager erstellt einen neuen TokenManager mit dem angegebenen Signatur-Secret
// und der Token-Laufzeit in Stunden.
func NewTokenManager(secret string, expiryHours int) *TokenManager {
	return &TokenManager{
		secret:      []byte(secret),
		expiryHours: expiryHours,
	}
}

// Generate erzeugt ein neues, mit HS256 signiertes JWT für einen Benutzer.
// Eine zufällige 16-Byte-ID (jti) stellt sicher, dass auch parallele Logins in derselben Sekunde
// immer unterschiedliche Tokens und eindeutige Token-Hashes für user_sessions erhalten.
func (tm *TokenManager) Generate(userID int64, email string) (string, time.Time, error) {
	now := time.Now().UTC()
	expiresAt := now.Add(time.Duration(tm.expiryHours) * time.Hour)
	jtiBytes := make([]byte, 16)
	if _, err := rand.Read(jtiBytes); err != nil {
		return "", time.Time{}, err
	}
	claims := Claims{
		UserID: userID,
		Email:  email,
		RegisteredClaims: jwt.RegisteredClaims{
			ID:        hex.EncodeToString(jtiBytes),
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(expiresAt),
			Issuer:    "golang-flutter-backend",
		},
	}

	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	signed, err := token.SignedString(tm.secret)
	if err != nil {
		return "", time.Time{}, err
	}
	return signed, expiresAt, nil
}

// Validate prüft die Signatur, die Signaturmethode (HMAC) und das Ablaufdatum eines JWT
// und gibt bei Erfolg die enthaltenen Claims zurück.
func (tm *TokenManager) Validate(tokenString string) (*Claims, error) {
	token, err := jwt.ParseWithClaims(tokenString, &Claims{}, func(token *jwt.Token) (any, error) {
		if _, ok := token.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, errors.New("ungültige signaturmethode")
		}
		return tm.secret, nil
	})
	if err != nil {
		return nil, err
	}

	claims, ok := token.Claims.(*Claims)
	if !ok || !token.Valid {
		return nil, errors.New("ungültiges token")
	}

	return claims, nil
}

// HashToken berechnet den SHA-256-Hash eines JWT als Hex-String.
// In der Datenbank (user_sessions) wird nur dieser Hash gespeichert, niemals das Klartext-Token.
func HashToken(tokenString string) string {
	sum := sha256.Sum256([]byte(tokenString))
	return hex.EncodeToString(sum[:])
}
