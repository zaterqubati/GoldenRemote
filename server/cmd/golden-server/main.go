// golden-server: employee sign-in, published applications, permissions, running programs, admin panel.
package main

import (
	"crypto/hmac"
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"embed"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

//go:embed web
var web embed.FS

type session struct {
	user    string
	expires time.Time
}
type ticket struct {
	user, app string
	expires   time.Time
}
type running struct {
	ID    string    `json:"id"`
	User  string    `json:"user"`
	App   string    `json:"app"`
	Since time.Time `json:"since"`
	kill  chan struct{}
	once  sync.Once
}
type Server struct {
	*Store
	setup     string // one-time code that proves the first admin is at the server
	adminNets []*net.IPNet
	m         sync.Mutex
	admins    map[string]time.Time
	sessions  map[string]session
	tickets   map[string]ticket
	running   map[string]*running
	fails     map[string]*fail
}
type fail struct {
	n     int
	until time.Time
}

func randomToken() string {
	b := make([]byte, 24)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

const pbkdfRounds = 600000

func hashPassword(p string) string {
	salt := make([]byte, 16)
	rand.Read(salt)
	k, _ := pbkdf2.Key(sha256.New, p, salt, pbkdfRounds, 32)
	return hex.EncodeToString(salt) + ":" + hex.EncodeToString(k)
}
func verifyPassword(h, p string) bool {
	a, b, ok := strings.Cut(h, ":")
	salt, e1 := hex.DecodeString(a)
	want, e2 := hex.DecodeString(b)
	if !ok || e1 != nil || e2 != nil {
		return false
	}
	k, err := pbkdf2.Key(sha256.New, p, salt, pbkdfRounds, 32)
	return err == nil && subtle.ConstantTimeCompare(k, want) == 1
}

// ---- guessing protection: 5 wrong tries lock the account name and slow the address down for 5 minutes

func (s *Server) locked(keys ...string) bool {
	s.m.Lock()
	defer s.m.Unlock()
	for _, k := range keys {
		if f := s.fails[k]; f != nil && time.Now().Before(f.until) && f.n >= limit(k) {
			return true
		}
	}
	return false
}
func limit(k string) int {
	if strings.HasPrefix(k, "ip:") {
		return 30 // a whole branch can share one internet address
	}
	return 5
}
func (s *Server) failed(keys ...string) {
	s.m.Lock()
	defer s.m.Unlock()
	for _, k := range keys {
		f := s.fails[k]
		if f == nil || time.Now().After(f.until) {
			f = &fail{}
			s.fails[k] = f
		}
		f.n++
		f.until = time.Now().Add(5 * time.Minute)
	}
}
func (s *Server) cleared(k string) { s.m.Lock(); delete(s.fails, k); s.m.Unlock() }

// ---- small helpers

func ip(r *http.Request) string { h, _, _ := net.SplitHostPort(r.RemoteAddr); return h }
func reply(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}
func bad(w http.ResponseWriter, code int, why string) {
	reply(w, code, map[string]string{"error": why})
}
func body(w http.ResponseWriter, r *http.Request, v any) bool {
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 400<<10)).Decode(v) != nil {
		bad(w, 400, "bad_request")
		return false
	}
	return true
}

// ---- employee API (used by the Golden Remote client)

type appInfo struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Icon string `json:"icon"`
}

func (s *Server) allowedApps(name string) ([]appInfo, *User) {
	s.mu.Lock()
	defer s.mu.Unlock()
	u := s.d.user(name)
	if u == nil || !u.Enabled {
		return nil, nil
	}
	out := []appInfo{}
	for _, a := range s.d.Apps {
		if a.Enabled && u.may(a.ID) {
			out = append(out, appInfo{a.ID, a.Name, a.Icon})
		}
	}
	c := *u
	return out, &c
}

func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	var q struct{ User, Password string }
	if !body(w, r, &q) {
		return
	}
	name := account(q.User)
	ku, ki := "user:"+name, "ip:"+ip(r)
	if s.locked(ku, ki) {
		bad(w, 429, "locked")
		return
	}
	// same answer for a wrong password, an unknown account and an account not added to Golden Remote
	apps, u := s.allowedApps(name)
	if name == "" || !checkPassword(name, q.Password) || u == nil {
		s.failed(ku, ki)
		s.log("login_failed", name, "", ip(r))
		bad(w, 401, "login")
		return
	}
	s.cleared(ku)
	t := randomToken()
	s.m.Lock()
	s.sessions[t] = session{name, time.Now().Add(12 * time.Hour)}
	s.m.Unlock()
	s.log("login", name, "", ip(r))
	open := 0 // the client reconnects by itself when programs are still open from before
	s.m.Lock()
	for _, x := range s.running {
		if x.User == name {
			open++
		}
	}
	s.m.Unlock()
	s.mu.Lock()
	set := s.d.Settings
	s.mu.Unlock()
	reply(w, 200, map[string]any{"token": t, "display": u.Display, "account": name, "company": set.Company, "rdpHost": set.RdpHost, "rdpPort": set.RdpPort, "remoteProgram": "golden", "open": open, "apps": apps})
}

func (s *Server) employee(w http.ResponseWriter, r *http.Request) string {
	t := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
	s.m.Lock()
	x, ok := s.sessions[t]
	s.m.Unlock()
	if ok && time.Now().Before(x.expires) {
		if _, u := s.allowedApps(x.user); u != nil {
			return x.user
		}
	}
	bad(w, 401, "session")
	return ""
}

func (s *Server) apps(w http.ResponseWriter, r *http.Request) {
	if n := s.employee(w, r); n != "" {
		a, _ := s.allowedApps(n)
		reply(w, 200, map[string]any{"apps": a})
	}
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	s.m.Lock()
	delete(s.sessions, strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer "))
	s.m.Unlock()
	reply(w, 200, map[string]bool{"ok": true})
}

// launch checks the permission and gives out a one-time ticket. The program path never leaves the server.
func (s *Server) launch(w http.ResponseWriter, r *http.Request) {
	n := s.employee(w, r)
	if n == "" {
		return
	}
	var q struct{ App string }
	if !body(w, r, &q) {
		return
	}
	s.mu.Lock()
	u, a := s.d.user(n), s.d.app(q.App)
	ok := u != nil && u.Enabled && a != nil && a.Enabled && u.may(q.App)
	max := 0
	if ok {
		max = a.MaxPerUser
	}
	s.mu.Unlock()
	if !ok {
		s.log("denied", n, q.App, ip(r))
		bad(w, 403, "not_allowed")
		return
	}
	s.m.Lock()
	c := 0
	for _, x := range s.running {
		if x.User == n && x.App == q.App {
			c++
		}
	}
	for k, x := range s.tickets {
		if time.Now().After(x.expires) {
			delete(s.tickets, k)
		} else if x.user == n && x.app == q.App {
			c++
		}
	}
	if max > 0 && c >= max {
		s.m.Unlock()
		bad(w, 409, "already_open")
		return
	}
	t := randomToken()
	s.tickets[t] = ticket{n, q.App, time.Now().Add(90 * time.Second)}
	s.m.Unlock()
	reply(w, 200, map[string]string{"ticket": t})
}

// ---- launcher API: only on 127.0.0.1, called by golden-launcher inside the employee's Windows session

func (s *Server) sign(id, user, app string) string {
	h := hmac.New(sha256.New, []byte(s.d.Secret))
	fmt.Fprintf(h, "%s\n%s\n%s", id, user, app)
	return hex.EncodeToString(h.Sum(nil))
}

func (s *Server) localRun(w http.ResponseWriter, r *http.Request) {
	var q struct{ Ticket, User, ID, App, Key string }
	if !body(w, r, &q) {
		return
	}
	me := account(q.User)
	first := map[string]string{}
	x := &running{User: me, Since: time.Now(), kill: make(chan struct{})}
	if q.Key != "" { // the server restarted while the program was open: the launcher reports back in
		if subtle.ConstantTimeCompare([]byte(s.sign(q.ID, me, q.App)), []byte(q.Key)) != 1 {
			bad(w, 403, "ticket")
			return
		}
		x.ID, x.App = q.ID, q.App
	} else {
		s.m.Lock()
		t, ok := s.tickets[q.Ticket]
		if ok && t.user == me {
			delete(s.tickets, q.Ticket)
		}
		s.m.Unlock()
		if !ok || t.user != me || time.Now().After(t.expires) {
			s.log("ticket_refused", me, "", "")
			bad(w, 403, "ticket")
			return
		}
		s.mu.Lock()
		a := s.d.app(t.app)
		if a != nil {
			first["path"], first["args"] = a.Path, a.Args
			if a.Docs {
				first["folder"] = "documents"
			}
		}
		s.mu.Unlock()
		if a == nil {
			bad(w, 403, "ticket")
			return
		}
		x.ID, x.App = randomToken(), t.app
		s.log("open", me, x.App, "")
	}
	first["id"], first["app"], first["key"] = x.ID, x.App, s.sign(x.ID, me, x.App)
	s.m.Lock()
	s.running[x.ID] = x
	s.m.Unlock()
	w.Header().Set("Content-Type", "application/x-ndjson")
	send := func(v any) bool {
		b, _ := json.Marshal(v)
		_, err := w.Write(append(b, '\n'))
		w.(http.Flusher).Flush()
		return err == nil
	}
	kill := x.kill
	ok := send(first)
	tick := time.NewTicker(5 * time.Second)
	defer tick.Stop()
	for ok {
		select {
		case <-r.Context().Done():
			ok = false
		case <-tick.C:
			ok = send(map[string]int{"ping": 1})
		case <-kill:
			send(map[string]int{"close": 1})
			kill = nil
		}
	}
	s.m.Lock()
	if s.running[x.ID] == x {
		delete(s.running, x.ID)
	}
	s.m.Unlock()
}

func (s *Server) localEnd(w http.ResponseWriter, r *http.Request) {
	var q struct{ User, ID, App, Key, Error string }
	if !body(w, r, &q) {
		return
	}
	me := account(q.User)
	if subtle.ConstantTimeCompare([]byte(s.sign(q.ID, me, q.App)), []byte(q.Key)) != 1 {
		bad(w, 403, "ticket")
		return
	}
	k := "close"
	if q.Error != "" {
		k = "start_failed"
		log.Printf("start failed: user=%s app=%s: %.300q", me, q.App, q.Error)
	}
	s.log(k, me, q.App, "")
	reply(w, 200, map[string]bool{"ok": true})
}

// ---- admin API

func (s *Server) adminOnly(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := r.Cookie("gr_admin")
		ok := false
		if err == nil {
			s.m.Lock()
			t, f := s.admins[c.Value]
			if ok = f && time.Now().Before(t); ok {
				s.admins[c.Value] = time.Now().Add(time.Hour)
			}
			s.m.Unlock()
		}
		if !ok {
			bad(w, 401, "admin")
			return
		}
		h(w, r)
	}
}

func (s *Server) adminStart(w http.ResponseWriter) {
	t := randomToken()
	s.m.Lock()
	s.admins[t] = time.Now().Add(time.Hour)
	s.m.Unlock()
	http.SetCookie(w, &http.Cookie{Name: "gr_admin", Value: t, Path: "/admin", HttpOnly: true, Secure: true, SameSite: http.SameSiteStrictMode})
	reply(w, 200, map[string]bool{"ok": true})
}

func (s *Server) adminLogin(w http.ResponseWriter, r *http.Request) {
	var q struct{ Password, Code string }
	if !body(w, r, &q) {
		return
	}
	ki := "admin:" + ip(r)
	if s.locked(ki) {
		bad(w, 429, "locked")
		return
	}
	s.mu.Lock()
	h := s.d.AdminHash
	s.mu.Unlock()
	if h == "" {
		if subtle.ConstantTimeCompare([]byte(strings.ToUpper(strings.TrimSpace(q.Code))), []byte(s.setup)) != 1 {
			s.failed(ki)
			bad(w, 401, "code")
			return
		}
		if len([]rune(q.Password)) < 10 {
			bad(w, 400, "short")
			return
		}
		n := hashPassword(q.Password)
		if err := s.change(func(d *Data) error {
			if d.AdminHash != "" {
				return errors.New("exists")
			}
			d.AdminHash = n
			return nil
		}); err != nil {
			bad(w, 409, "exists")
			return
		}
		os.Remove(filepath.Join(s.dir, "setup-code.txt"))
	} else if !verifyPassword(h, q.Password) {
		s.failed(ki)
		s.log("admin_failed", "", "", ip(r))
		bad(w, 401, "login")
		return
	}
	s.cleared(ki)
	s.log("admin", "", "", ip(r))
	s.adminStart(w)
}

func (s *Server) adminHello(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	reply(w, 200, map[string]bool{"setup": s.d.AdminHash == ""})
}

func (s *Server) adminState(w http.ResponseWriter, r *http.Request) {
	s.m.Lock()
	run := []*running{}
	for _, x := range s.running {
		run = append(run, x)
	}
	s.m.Unlock()
	sort.Slice(run, func(i, j int) bool { return run[i].Since.Before(run[j].Since) })
	s.mu.Lock()
	defer s.mu.Unlock()
	ev := s.events
	if len(ev) > 150 {
		ev = ev[len(ev)-150:]
	}
	reply(w, 200, map[string]any{"settings": s.d.Settings, "apps": nn(s.d.Apps), "users": nn(s.d.Users), "running": run, "events": nn(ev), "now": time.Now()})
}
func nn[T any](x []T) []T {
	if x == nil {
		return []T{}
	}
	return x
}

type userErr string

func (e userErr) Error() string { return string(e) }

func (s *Server) finish(w http.ResponseWriter, err error) {
	var u userErr
	switch {
	case err == nil:
		reply(w, 200, map[string]bool{"ok": true})
	case errors.As(err, &u):
		bad(w, 400, string(u))
	default:
		log.Print("save: ", err)
		bad(w, 500, "disk")
	}
}

var idRe = regexp.MustCompile(`^[a-z0-9]{1,24}$`)
var iconRe = regexp.MustCompile(`^data:image/(png|jpeg);base64,[A-Za-z0-9+/=]+$`)

func (s *Server) saveApp(w http.ResponseWriter, r *http.Request) {
	var a App
	if !body(w, r, &a) {
		return
	}
	a.Name, a.Path, a.Args = strings.TrimSpace(a.Name), strings.Trim(strings.TrimSpace(a.Path), `"`), strings.TrimSpace(a.Args)
	s.finish(w, s.change(func(d *Data) error {
		if a.Name == "" || len([]rune(a.Name)) > 60 {
			return userErr("name")
		}
		if !(regexp.MustCompile(`^[A-Za-z]:\\.+\.(?i:exe|cmd|bat)$`).MatchString(a.Path) || (authName != "windows" && strings.HasPrefix(a.Path, "/"))) {
			return userErr("path")
		}
		if a.Icon != "" && (len(a.Icon) > 200<<10 || !iconRe.MatchString(a.Icon)) {
			return userErr("icon")
		}
		if a.MaxPerUser < 0 || a.MaxPerUser > 20 {
			return userErr("max")
		}
		if a.ID == "" {
			a.ID = "a" + strings.ToLower(regexp.MustCompile(`[^A-Za-z0-9]`).ReplaceAllString(randomToken(), "0")[:10])
			d.Apps = append(d.Apps, &a)
			return nil
		}
		x := d.app(a.ID)
		if x == nil || !idRe.MatchString(a.ID) {
			return userErr("missing")
		}
		*x = a
		return nil
	}))
}

func (s *Server) deleteApp(w http.ResponseWriter, r *http.Request) {
	var q struct{ ID string }
	if !body(w, r, &q) {
		return
	}
	s.finish(w, s.change(func(d *Data) error {
		k := d.Apps[:0]
		for _, a := range d.Apps {
			if a.ID != q.ID {
				k = append(k, a)
			}
		}
		d.Apps = k
		for _, u := range d.Users {
			l := []string{}
			for _, a := range u.Apps {
				if a != q.ID {
					l = append(l, a)
				}
			}
			u.Apps = l
		}
		return nil
	}))
}

func (s *Server) saveUser(w http.ResponseWriter, r *http.Request) {
	var q struct {
		User
		New bool `json:"new"`
	}
	if !body(w, r, &q) {
		return
	}
	q.Name, q.Display = account(q.Name), strings.TrimSpace(q.Display)
	s.finish(w, s.change(func(d *Data) error {
		if q.Name == "" {
			return userErr("account")
		}
		if q.Display == "" {
			q.Display = q.Name
		}
		if len([]rune(q.Display)) > 60 {
			return userErr("name")
		}
		l := []string{}
		for _, a := range d.Apps { // only applications that exist
			if q.may(a.ID) {
				l = append(l, a.ID)
			}
		}
		n := User{q.Name, q.Display, q.Enabled, l}
		x := d.user(q.Name)
		if q.New && x != nil {
			return userErr("exists")
		}
		if !q.New && x == nil {
			return userErr("missing")
		}
		if x == nil {
			d.Users = append(d.Users, &n)
		} else {
			*x = n
		}
		return nil
	}))
}

func (s *Server) deleteUser(w http.ResponseWriter, r *http.Request) {
	var q struct{ Name string }
	if !body(w, r, &q) {
		return
	}
	s.finish(w, s.change(func(d *Data) error {
		k := d.Users[:0]
		for _, u := range d.Users {
			if u.Name != q.Name {
				k = append(k, u)
			}
		}
		d.Users = k
		return nil
	}))
}

var hostRe = regexp.MustCompile(`^[A-Za-z0-9.\-]{1,253}$`)

func (s *Server) saveSettings(w http.ResponseWriter, r *http.Request) {
	var q Settings
	if !body(w, r, &q) {
		return
	}
	s.finish(w, s.change(func(d *Data) error {
		q.Company, q.RdpHost = strings.TrimSpace(q.Company), strings.TrimSpace(q.RdpHost)
		if len([]rune(q.Company)) > 80 {
			return userErr("name")
		}
		if !hostRe.MatchString(q.RdpHost) {
			return userErr("host")
		}
		if q.RdpPort < 1 || q.RdpPort > 65535 {
			return userErr("port")
		}
		d.Settings = q
		return nil
	}))
}

func (s *Server) closeProgram(w http.ResponseWriter, r *http.Request) {
	var q struct{ ID string }
	if !body(w, r, &q) {
		return
	}
	s.m.Lock()
	x := s.running[q.ID]
	s.m.Unlock()
	if x == nil {
		bad(w, 404, "missing")
		return
	}
	x.once.Do(func() { close(x.kill) })
	s.log("closed_by_admin", x.User, x.App, ip(r))
	reply(w, 200, map[string]bool{"ok": true})
}

// guard adds safe headers, and keeps the admin panel on the local network. Changes need our own header, so another site cannot send them.
func (s *Server) guard(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		d := w.Header()
		d.Set("X-Content-Type-Options", "nosniff")
		d.Set("X-Frame-Options", "DENY")
		d.Set("Referrer-Policy", "no-referrer")
		d.Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'")
		if strings.HasPrefix(r.URL.Path, "/admin") {
			a := net.ParseIP(ip(r))
			ok := false
			for _, n := range s.adminNets {
				ok = ok || (a != nil && n.Contains(a))
			}
			if !ok {
				http.NotFound(w, r)
				return
			}
			if r.Method == "POST" && r.Header.Get("X-Golden") != "1" {
				bad(w, 403, "origin")
				return
			}
		}
		h.ServeHTTP(w, r)
	})
}

func (s *Server) routes() http.Handler {
	m := http.NewServeMux()
	m.HandleFunc("POST /api/login", s.login)
	m.HandleFunc("GET /api/apps", s.apps)
	m.HandleFunc("POST /api/launch", s.launch)
	m.HandleFunc("POST /api/logout", s.logout)
	m.HandleFunc("GET /admin/api/hello", s.adminHello)
	m.HandleFunc("POST /admin/api/login", s.adminLogin)
	for p, h := range map[string]http.HandlerFunc{"GET /admin/api/state": s.adminState, "POST /admin/api/app": s.saveApp, "POST /admin/api/app/delete": s.deleteApp, "POST /admin/api/user": s.saveUser,
		"POST /admin/api/user/delete": s.deleteUser, "POST /admin/api/settings": s.saveSettings, "POST /admin/api/close": s.closeProgram} {
		m.HandleFunc(p, s.adminOnly(h))
	}
	m.HandleFunc("POST /admin/api/logout", func(w http.ResponseWriter, r *http.Request) {
		if c, err := r.Cookie("gr_admin"); err == nil {
			s.m.Lock()
			delete(s.admins, c.Value)
			s.m.Unlock()
		}
		reply(w, 200, map[string]bool{"ok": true})
	})
	for u, f := range map[string][2]string{"/admin/{$}": {"admin.html", "text/html"}, "/admin/admin.js": {"admin.js", "text/javascript"}, "/admin/admin.css": {"admin.css", "text/css"}} {
		b, _ := web.ReadFile("web/" + f[0])
		m.HandleFunc("GET "+u, func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", f[1]+"; charset=utf-8")
			w.Header().Set("Cache-Control", "no-cache")
			w.Write(b)
		})
	}
	return s.guard(m)
}

// certificate makes one on first start; the installer uses the same one for Windows remote sessions.
func certificate(dir, host string) (tls.Certificate, error) {
	cp, kp := filepath.Join(dir, "server.crt"), filepath.Join(dir, "server.key")
	if _, err := os.Stat(cp); errors.Is(err, os.ErrNotExist) {
		k, err := rsa.GenerateKey(rand.Reader, 3072) // RSA: Windows remote sessions share this certificate
		if err != nil {
			return tls.Certificate{}, err
		}
		n, _ := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 120))
		t := &x509.Certificate{SerialNumber: n, Subject: pkix.Name{CommonName: host}, NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().AddDate(5, 0, 0), KeyUsage: x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}, BasicConstraintsValid: true}
		if a := net.ParseIP(host); a != nil {
			t.IPAddresses = []net.IP{a}
		} else {
			t.DNSNames = []string{host}
		}
		b, err := x509.CreateCertificate(rand.Reader, t, t, &k.PublicKey, k)
		if err != nil {
			return tls.Certificate{}, err
		}
		if err := os.WriteFile(kp, pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(k)}), 0o600); err != nil {
			return tls.Certificate{}, err
		}
		if err := os.WriteFile(cp, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: b}), 0o644); err != nil {
			return tls.Certificate{}, err
		}
	}
	return tls.LoadX509KeyPair(cp, kp)
}

func main() {
	dir := flag.String("data", "data", "data folder")
	addr := flag.String("listen", ":8443", "address for clients and the admin panel")
	local := flag.String("local", "127.0.0.1:8445", "address for golden-launcher, this computer only")
	host := flag.String("host", "localhost", "server name that employees connect to (used for a new certificate)")
	nets := flag.String("admin-from", "127.0.0.0/8,::1/128,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16", "networks that may open the admin panel")
	logTo := flag.String("log", "", "write messages to this file")
	initOnly := flag.Bool("init", false, "create the data folder and certificate, then stop (used by the installer)")
	flag.Parse()
	if *logTo != "" {
		if i, e := os.Stat(*logTo); e == nil && i.Size() > 5<<20 {
			os.Rename(*logTo, *logTo+".old")
		}
		f, e := os.OpenFile(*logTo, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
		if e != nil {
			log.Fatal(e)
		}
		log.SetOutput(f)
	}
	st, err := openStore(*dir)
	if err != nil {
		log.Fatal(err)
	}
	s := &Server{Store: st, admins: map[string]time.Time{}, sessions: map[string]session{}, tickets: map[string]ticket{}, running: map[string]*running{}, fails: map[string]*fail{}}
	for _, n := range strings.Split(*nets, ",") {
		_, x, err := net.ParseCIDR(strings.TrimSpace(n))
		if err != nil {
			log.Fatal("admin-from: ", err)
		}
		s.adminNets = append(s.adminNets, x)
	}
	if h, _, e := net.SplitHostPort(*local); e != nil || net.ParseIP(h) == nil || !net.ParseIP(h).IsLoopback() {
		log.Fatal("local must be a 127.0.0.1 address")
	}
	if st.d.Settings.RdpHost == "" {
		st.d.Settings.RdpHost = *host
	}
	if st.d.AdminHash == "" && *initOnly {
		s.setup = "-" // the running server writes the real code
	} else if st.d.AdminHash == "" {
		b := make([]byte, 5)
		rand.Read(b)
		s.setup = strings.ToUpper(hex.EncodeToString(b))
		os.WriteFile(filepath.Join(*dir, "setup-code.txt"), []byte(s.setup+"\n"), 0o600)
		log.Print("first start: the setup code is in setup-code.txt in the data folder")
	}
	c, err := certificate(*dir, *host)
	if err != nil {
		log.Fatal("certificate: ", err)
	}
	if *initOnly {
		return
	}
	go func() { // forget old sign-ins
		for range time.Tick(time.Minute) {
			s.m.Lock()
			n := time.Now()
			for k, x := range s.sessions {
				if n.After(x.expires) {
					delete(s.sessions, k)
				}
			}
			for k, x := range s.admins {
				if n.After(x) {
					delete(s.admins, k)
				}
			}
			for k, x := range s.fails {
				if n.After(x.until) {
					delete(s.fails, k)
				}
			}
			s.m.Unlock()
		}
	}()
	lm := http.NewServeMux()
	lm.HandleFunc("POST /local/run", s.localRun)
	lm.HandleFunc("POST /local/end", s.localEnd)
	go func() {
		log.Fatal((&http.Server{Addr: *local, Handler: lm, ReadHeaderTimeout: 5 * time.Second}).ListenAndServe())
	}()
	log.Printf("listening on %s, passwords checked by: %s", *addr, authName)
	v := &http.Server{Addr: *addr, Handler: s.routes(), ReadTimeout: 15 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: time.Minute, ErrorLog: log.New(io.Discard, "", 0), TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12, Certificates: []tls.Certificate{c}}}
	log.Fatal(v.ListenAndServeTLS("", ""))
}
