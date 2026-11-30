package realtime

import (
	"encoding/json"
	"log"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

const (
	writeWait  = 10 * time.Second
	pongWait   = 60 * time.Second
	pingPeriod = 30 * time.Second
)

type Event struct {
	Type   string `json:"type"`
	Reason string `json:"reason,omitempty"`
	UserID int64  `json:"user_id,omitempty"`
}

type Client struct {
	hub       *Hub
	userID    int64
	tokenHash string
	conn      *websocket.Conn
	send      chan []byte
	closeOnce sync.Once
}

type Hub struct {
	mu      sync.RWMutex
	clients map[int64]map[*Client]struct{}
}

func NewHub() *Hub {
	return &Hub{
		clients: make(map[int64]map[*Client]struct{}),
	}
}

func (h *Hub) NewClient(userID int64, tokenHash string, conn *websocket.Conn) *Client {
	return &Client{
		hub:       h,
		userID:    userID,
		tokenHash: tokenHash,
		conn:      conn,
		send:      make(chan []byte, 16),
	}
}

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

func (h *Hub) NotifyProfileUpdated(userID int64) {
	h.broadcastUserEvent(userID, "profile_updated")
}

func (h *Hub) NotifyProjectsUpdated(userID int64) {
	h.broadcastUserEvent(userID, "projects_updated")
}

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

func (c *Client) closeSend() {
	c.closeOnce.Do(func() {
		close(c.send)
	})
}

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
