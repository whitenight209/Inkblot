package main

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

const uuid = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"

var idPattern = regexp.MustCompile("^" + uuid + "$")
var mediaPattern = regexp.MustCompile("^/v2/(Assets/" + uuid + "|Videos/" + uuid + `\.(mp4|m4v|mov))$`)

type server struct {
	dir, token string
	mu         sync.RWMutex
	tag        string
	history    map[string]manifest
}

func etag(data []byte) string { return fmt.Sprintf(`"%x"`, sha256.Sum256(data)) }

func openServer(dir, token string) (*server, error) {
	if len(token) < 32 || strings.ContainsAny(token, " \t\r\n") {
		return nil, errors.New("set INKBLOT_TOKEN to a random token (32+ characters)")
	}
	for _, sub := range []string{"Assets", "Videos"} {
		if err := os.MkdirAll(filepath.Join(dir, sub), 0700); err != nil {
			return nil, err
		}
	}
	s := &server{dir: dir, token: token}
	data, err := os.ReadFile(filepath.Join(dir, "Library-v2.json"))
	if err == nil {
		if !valid(data) {
			return nil, errors.New("invalid stored library")
		}
		s.tag = etag(data)
	} else if !os.IsNotExist(err) {
		return nil, err
	}
	return s, nil
}

// Check the envelope and relationships before replacing the last readable snapshot.
// Preserve the original bytes, including unknown fields and Swift date precision.
func valid(data []byte) bool {
	var db struct {
		Version int
		Folders []struct {
			ID, Parent string
			Name       *string
		}
		Notes []struct {
			ID, Folder string
			Body       json.RawMessage
			Document   struct {
				Type    string
				Content []json.RawMessage
			}
			Created, Updated *float64
			Pinned           *bool
			Attachments      []json.RawMessage
		}
		Smart []struct {
			ID          string
			Name, Query *string
		}
	}
	if json.Unmarshal(data, &db) != nil || db.Version != 2 || len(db.Folders) == 0 || db.Folders[0].Parent != "" || db.Notes == nil || db.Smart == nil {
		return false
	}
	parents := map[string]string{}
	seen := map[string]bool{}
	unique := func(id string) bool {
		key := strings.ToUpper(id)
		if seen[key] || !idPattern.MatchString(id) {
			return false
		}
		seen[key] = true
		return true
	}
	for _, f := range db.Folders {
		if f.Name == nil || !unique(f.ID) {
			return false
		}
		parents[f.ID] = f.Parent
	}
	state := map[string]int{"": 2}
	for id := range parents {
		current := id
		for state[current] == 0 {
			parent, ok := parents[current]
			if !ok {
				return false
			}
			state[current] = 1
			current = parent
		}
		if state[current] == 1 {
			return false
		}
		for current = id; state[current] == 1; current = parents[current] {
			state[current] = 2
		}
	}
	for _, n := range db.Notes {
		if _, ok := parents[n.Folder]; !ok || !unique(n.ID) || n.Body != nil || n.Document.Type != "doc" || len(n.Document.Content) == 0 || n.Created == nil || n.Updated == nil || n.Pinned == nil || n.Attachments == nil {
			return false
		}
	}
	for _, f := range db.Smart {
		if !unique(f.ID) || f.Name == nil || f.Query == nil {
			return false
		}
	}
	return true
}

func (s *server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+s.token)) != 1 {
		w.WriteHeader(401)
		return
	}
	if strings.HasPrefix(r.URL.Path, "/v1/") {
		w.WriteHeader(410)
		return
	}
	delta := r.URL.Path == "/v2/delta"
	library := r.URL.Path == "/v2/library" || delta
	if library {
		w.Header().Set("X-Inkblot-Delta", "1")
	}
	name := "Library-v2.json"
	limit := int64(128 << 20)
	if !library {
		if !mediaPattern.MatchString(r.URL.Path) {
			w.WriteHeader(404)
			return
		}
		name = strings.TrimPrefix(r.URL.Path, "/v2/")
		limit = 2 << 30
	}
	path := filepath.Join(s.dir, name)
	switch r.Method {
	case "GET", "HEAD":
		if library && (delta || r.Header.Get("X-Inkblot-Delta") == "1") && r.Method == "GET" && s.deltaGET(w, r, path) {
			return
		}
		s.mu.RLock()
		if library && s.tag != "" {
			w.Header().Set("ETag", s.tag)
			w.Header().Set("Content-Type", "application/json")
			if r.Header.Get("If-None-Match") == s.tag {
				s.mu.RUnlock()
				w.WriteHeader(304)
				return
			}
		} else {
			w.Header().Set("Content-Type", "application/octet-stream")
		}
		f, err := os.Open(path)
		s.mu.RUnlock()
		if os.IsNotExist(err) {
			w.WriteHeader(404)
			return
		}
		if err != nil {
			w.WriteHeader(500)
			return
		}
		defer f.Close()
		info, err := f.Stat()
		if err != nil {
			w.WriteHeader(500)
			return
		}
		w.Header().Set("Content-Length", fmt.Sprint(info.Size()))
		if r.Method == "GET" {
			io.Copy(w, f)
		}
	case "PUT":
		create := r.Header.Get("If-None-Match") == "*"
		match := r.Header.Get("If-Match")
		if !create && (!library || match == "") {
			w.WriteHeader(428)
			return
		}
		f, err := os.CreateTemp(filepath.Dir(path), ".upload-*")
		if err != nil {
			w.WriteHeader(500)
			return
		}
		defer os.Remove(f.Name())
		defer f.Close()
		_, err = io.Copy(f, http.MaxBytesReader(w, r.Body, limit))
		var large *http.MaxBytesError
		if errors.As(err, &large) {
			w.WriteHeader(413)
			return
		}
		if err != nil || f.Sync() != nil || f.Close() != nil {
			w.WriteHeader(500)
			return
		}
		var tag string
		if library {
			data, err := os.ReadFile(f.Name())
			if err != nil {
				w.WriteHeader(500)
				return
			}
			if delta {
				if match == "" || create {
					w.WriteHeader(428)
					return
				}
				s.mu.RLock()
				if match != s.tag {
					s.mu.RUnlock()
					w.WriteHeader(412)
					return
				}
				previous, readErr := os.ReadFile(path)
				s.mu.RUnlock()
				if readErr != nil {
					w.WriteHeader(500)
					return
				}
				data, err = expand(previous, data)
				if err != nil {
					w.WriteHeader(422)
					return
				}
				if int64(len(data)) > limit {
					w.WriteHeader(413)
					return
				}
				tmp, err := os.OpenFile(f.Name(), os.O_WRONLY|os.O_TRUNC, 0600)
				if err != nil {
					w.WriteHeader(500)
					return
				}
				_, err = tmp.Write(data)
				syncErr := tmp.Sync()
				if tmp.Close() != nil || err != nil || syncErr != nil {
					w.WriteHeader(500)
					return
				}
			}
			if !valid(data) {
				w.WriteHeader(422)
				return
			}
			tag = etag(data)
		}
		s.mu.Lock()
		defer s.mu.Unlock()
		if library {
			if (create && s.tag != "") || (!create && match != s.tag) {
				w.WriteHeader(412)
				return
			}
			s.rememberPrevious(path)
			if os.Rename(f.Name(), path) != nil {
				w.WriteHeader(500)
				return
			}
			s.tag = tag
			w.Header().Set("ETag", tag)
		} else if err := os.Link(f.Name(), path); err != nil {
			if os.IsExist(err) {
				w.WriteHeader(412)
			} else {
				w.WriteHeader(500)
			}
			return
		}
		w.WriteHeader(204)
	default:
		w.Header().Set("Allow", "GET, HEAD, PUT")
		w.WriteHeader(405)
	}
}

func main() {
	dir := os.Getenv("INKBLOT_DATA")
	if dir == "" {
		dir = "data"
	}
	s, err := openServer(dir, os.Getenv("INKBLOT_TOKEN"))
	if err != nil {
		log.Fatal(err)
	}
	addr := os.Getenv("INKBLOT_LISTEN")
	if addr == "" {
		addr = "127.0.0.1:8787"
	}
	log.Print("Inkblot listening on ", addr)
	log.Fatal((&http.Server{Addr: addr, Handler: s, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 30 * time.Minute, WriteTimeout: 30 * time.Minute, IdleTimeout: 60 * time.Second}).ListenAndServe())
}
