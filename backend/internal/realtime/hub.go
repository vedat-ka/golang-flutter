// Package realtime implementiert den WebSocket-Hub für Live-Benachrichtigungen
// (z. B. sofortiges Abmelden auf allen Geräten sowie Echtzeit-Sync für Profil und Projekte).
package realtime

import (
	"encoding/json"
	"log"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

const (
	// writeWait legt das maximale Zeitlimit zum Schreiben einer WebSocket-Nachricht fest.
	writeWait = 10 * time.Second
	// pongWait bestimmt, wie lange auf eine Pong-Antwort des Clients gewartet wird, bevor die Verbindung als tot gilt.
	pongWait = 60 * time.Second
	// pingPeriod legt das Intervall für Server-Pings fest (muss kürzer als pongWait sein).
	pingPeriod = 30 * time.Second
)

// Event beschreibt das JSON-Format aller Nachrichten, die der Server über WebSocket an Clients sendet.
type Event struct {
	Type   string `json:"type"`
	Reason string `json:"reason,omitempty"`
	UserID int64  `json:"user_id,omitempty"`
}

// Client repräsentiert eine einzelne aktive WebSocket-Verbindung eines Benutzers (z. B. ein Browser-Tab oder Android-Gerät).
type Client struct {
	hub       *Hub
	userID    int64
	tokenHash string
	conn      *websocket.Conn
	send      chan []byte
	closeOnce sync.Once
}

// Hub verwaltet alle offenen WebSocket-Verbindungen thread-sicher, gruppiert nach userID.
type Hub struct {
	mu      sync.RWMutex
	clients map[int64]map[*Client]struct{}
}

// NewHub erzeugt einen leeren, einsatzbereiten WebSocket-Hub.
func NewHub() *Hub {
	return &Hub{
		clients: make(map[int64]map[*Client]struct{}),
	}
}

// NewClient erstellt eine neue Client-Instanz für eine frisch aufgewertete WebSocket-Verbindung
// inklusive gepuffertem Sendekanal.
func (h *Hub) NewClient(userID int64, tokenHash string, conn *websocket.Conn) *Client {
	return &Client{
		hub:       h,
		userID:    userID,
		tokenHash: tokenHash,
		conn:      conn,
		send:      make(chan []byte, 16),
	}
}

// Register trägt einen verbundenen Client unter seiner userID im Hub ein
// und sendet zur Bestätigung ein initiales "connected"-Event an den Client.
func (h *Hub) Register(c *Client) {
	h.mu.Lock()
	if h.clients[c.userID] == nil {
		h.clients[c.userID] = make(map[*Client]struct{})
	}
	h.clients[c.userID][c] = struct{}{}
	count := len(h.clients[c.userID])
	h.mu.Unlock()

	log.Printf("[WS] Client verbunden (user_id=%d, aktive Sockets=%d)", c.userID, count)

	if payload, err := json.Marshal(Event{Type: "connected", UserID: c.userID}); err == nil {
		c.enqueue(payload)
	}
}

// Unregister entfernt einen getrennten Client sauber aus dem Hub, schließt seinen Sendekanal
// und räumt leere Benutzereinträge auf.
func (h *Hub) Unregister(c *Client) {
	h.mu.Lock()
	if userClients, ok := h.clients[c.userID]; ok {
		if _, exists := userClients[c]; exists {
			delete(userClients, c)
			c.closeSend()
			if len(userClients) == 0 {
				delete(h.clients, c.userID)
			}
		}
	}
	h.mu.Unlock()
}

// NotifyLogoutAll sendet ein "logout_all"-Event an alle aktiven WebSocket-Clients eines Benutzers,
// entfernt sie aus dem Hub und schließt ihre Sendekanäle, damit alle Geräte sofort abgemeldet werden.
func (h *Hub) NotifyLogoutAll(userID int64, reason string) {
	payload, err := json.Marshal(Event{
		Type:   "logout_all",
		Reason: reason,
		UserID: userID,
	})
	if err != nil {
		return
	}

	h.mu.Lock()
	userClients := h.clients[userID]
	delete(h.clients, userID)
	h.mu.Unlock()

	for c := range userClients {
		c.enqueue(payload)
		c.closeSend()
	}

	log.Printf("[WS] logout_all gesendet an %d Client(s) (user_id=%d)", len(userClients), userID)
}

// NotifyProfileUpdated informiert alle aktiven Geräte eines Benutzers über geänderte Profildaten.
func (h *Hub) NotifyProfileUpdated(userID int64) {
	h.broadcastUserEvent(userID, "profile_updated")
}

// NotifyProjectsUpdated informiert alle aktiven Geräte eines Benutzers über erstellte, geänderte oder gelöschte Projekte.
func (h *Hub) NotifyProjectsUpdated(userID int64) {
	h.broadcastUserEvent(userID, "projects_updated")
}

// broadcastUserEvent serialisiert ein Event und stellt es nicht-blockierend allen aktiven Clients von userID zu,
// ohne deren WebSocket-Verbindungen zu schließen.
func (h *Hub) broadcastUserEvent(userID int64, eventType string) {
	payload, err := json.Marshal(Event{
		Type:   eventType,
		UserID: userID,
	})
	if err != nil {
		return
	}

	h.mu.RLock()
	userClients := h.clients[userID]
	targets := make([]*Client, 0, len(userClients))
	for c := range userClients {
		targets = append(targets, c)
	}
	h.mu.RUnlock()

	for _, c := range targets {
		c.enqueue(payload)
	}

	if len(targets) > 0 {
		log.Printf("[WS] %s gesendet an %d Client(s) (user_id=%d)", eventType, len(targets), userID)
	}
}

// enqueue legt eine Nachricht nicht-blockierend in den gepufferten Sendekanal des Clients.
// Ist der Kanal bereits voll oder geschlossen, wird die Nachricht sicher verworfen.
func (c *Client) enqueue(msg []byte) {
	defer func() {
		// Ignoriere Send auf bereits geschlossenem Channel
		_ = recover()
	}()
	select {
	case c.send <- msg:
	default:
	}
}

// closeSend schließt den Sendekanal genau einmal (via sync.Once), um Panics durch doppeltes Close zu vermeiden.
func (c *Client) closeSend() {
	c.closeOnce.Do(func() {
		close(c.send)
	})
}

// Run initialisiert Deadlines sowie den Pong-Handler für die WebSocket-Verbindung,
// startet writePump in einer eigenen Goroutine und blockiert anschließend in readPump bis zum Verbindungsende.
func (c *Client) Run() {
	// Zurücksetzen möglicher HTTP-Server-Deadlines nach Upgrade
	_ = c.conn.SetReadDeadline(time.Now().Add(pongWait))
	_ = c.conn.SetWriteDeadline(time.Time{})

	c.conn.SetReadLimit(1024)
	c.conn.SetPongHandler(func(string) error {
		return c.conn.SetReadDeadline(time.Now().Add(pongWait))
	})

	go c.writePump()
	c.readPump()
}

// readPump liest eingehende Frames (insbesondere Pongs und Close-Signale), um Verbindungsabbrüche zu erkennen,
// und meldet den Client beim Beenden automatisch vom Hub ab.
func (c *Client) readPump() {
	defer func() {
		c.hub.Unregister(c)
		_ = c.conn.Close()
	}()

	for {
		if _, _, err := c.conn.ReadMessage(); err != nil {
			return
		}
	}
}

// writePump schreibt Nachrichten aus dem Sendekanal auf die WebSocket-Verbindung
// und sendet regelmäßig Ping-Frames (Heartbeat), um die Verbindung offen zu halten.
func (c *Client) writePump() {
	ticker := time.NewTicker(pingPeriod)
	defer func() {
		ticker.Stop()
		_ = c.conn.Close()
	}()

	for {
		select {
		case message, ok := <-c.send:
			_ = c.conn.SetWriteDeadline(time.Now().Add(writeWait))
			if !ok {
				_ = c.conn.WriteMessage(
					websocket.CloseMessage,
					websocket.FormatCloseMessage(websocket.CloseNormalClosure, "session_ended"),
				)
				return
			}
			if err := c.conn.WriteMessage(websocket.TextMessage, message); err != nil {
				return
			}
		case <-ticker.C:
			_ = c.conn.SetWriteDeadline(time.Now().Add(writeWait))
			if err := c.conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}
