package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

type App struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	Path       string `json:"path"`
	Args       string `json:"args"`
	Icon       string `json:"icon"` // data:image/png;base64,... or empty
	MaxPerUser int    `json:"maxPerUser"`
	Enabled    bool   `json:"enabled"`
	Docs       bool   `json:"docs"` // start in the employee's Documents instead of the program's own folder
}

type User struct {
	Name    string   `json:"name"` // Windows account
	Display string   `json:"display"`
	Enabled bool     `json:"enabled"`
	Apps    []string `json:"apps"`
}

type Settings struct {
	Company string `json:"company"`
	RdpHost string `json:"rdpHost"`
	RdpPort int    `json:"rdpPort"`
}

type Data struct {
	AdminHash string   `json:"adminHash"`
	Secret    string   `json:"secret"`
	Settings  Settings `json:"settings"`
	Apps      []*App   `json:"apps"`
	Users     []*User  `json:"users"`
}

type Event struct {
	Time time.Time `json:"time"`
	Kind string    `json:"kind"`
	User string    `json:"user"`
	App  string    `json:"app"`
	IP   string    `json:"ip"`
}

type Store struct {
	mu     sync.Mutex
	dir    string
	d      Data
	events []Event
}

func openStore(dir string) (*Store, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	s := &Store{dir: dir, d: Data{Settings: Settings{RdpPort: 3389}}}
	b, err := os.ReadFile(filepath.Join(dir, "golden.json"))
	if err == nil {
		err = json.Unmarshal(b, &s.d)
	} else if errors.Is(err, os.ErrNotExist) {
		err = nil
	}
	if err != nil {
		return nil, err // never start over an unreadable file: that would erase the permissions
	}
	if s.d.Secret == "" {
		s.d.Secret = randomToken()
		if err := s.save(); err != nil {
			return nil, err
		}
	}
	if f, err := os.Open(filepath.Join(dir, "events.jsonl")); err == nil {
		sc := bufio.NewScanner(f)
		for sc.Scan() {
			var e Event
			if json.Unmarshal(sc.Bytes(), &e) == nil {
				s.events = append(s.events, e)
				if len(s.events) > 600 {
					s.events = append([]Event{}, s.events[300:]...)
				}
			}
		}
		f.Close()
	}
	return s, nil
}

// save writes a complete new file and swaps it in, so a power cut cannot leave half a file. Caller holds mu.
func (s *Store) save() error {
	b, _ := json.MarshalIndent(s.d, "", " ")
	p := filepath.Join(s.dir, "golden.json")
	f, err := os.OpenFile(p+".new", os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	_, err = f.Write(b)
	if e := f.Sync(); err == nil {
		err = e
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(p+".new", p)
}

// change applies fn to the data and keeps it only if it validates and reaches the disk.
func (s *Store) change(fn func(d *Data) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	old, _ := json.Marshal(s.d)
	err := fn(&s.d)
	if err == nil {
		err = s.save()
	}
	if err != nil {
		s.d = Data{}
		json.Unmarshal(old, &s.d)
	}
	return err
}

func (s *Store) log(kind, user, app, ip string) {
	e := Event{time.Now(), kind, user, app, ip}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.events = append(s.events, e)
	if len(s.events) > 600 {
		s.events = append([]Event{}, s.events[300:]...)
	}
	if f, err := os.OpenFile(filepath.Join(s.dir, "events.jsonl"), os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600); err == nil {
		b, _ := json.Marshal(e)
		f.Write(append(b, '\n'))
		f.Close()
	}
}

func (d *Data) app(id string) *App {
	for _, a := range d.Apps {
		if a.ID == id {
			return a
		}
	}
	return nil
}

func (d *Data) user(name string) *User {
	for _, u := range d.Users {
		if u.Name == name {
			return u
		}
	}
	return nil
}

func (u *User) may(id string) bool {
	for _, a := range u.Apps {
		if a == id {
			return true
		}
	}
	return false
}

var accountRe = regexp.MustCompile(`^[^\\/"\[\]:;|=,+*?<>@\x00-\x1f]{1,64}$`)

// account turns "SERVER\Ahmed" or "Ahmed" into "ahmed": Windows account names ignore case.
func account(s string) string {
	s = strings.TrimSpace(s)
	if i := strings.LastIndex(s, `\`); i >= 0 {
		s = s[i+1:]
	}
	s = strings.ToLower(s)
	if !accountRe.MatchString(s) {
		return ""
	}
	return s
}
