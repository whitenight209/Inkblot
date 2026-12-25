package main

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"net/http"
	"os"
)

type manifest map[string][32]byte
type envelope map[string]json.RawMessage

func split(data []byte) (envelope, []json.RawMessage, []string, error) {
	var db envelope
	var notes []json.RawMessage
	if json.Unmarshal(data, &db) != nil || json.Unmarshal(db["notes"], &notes) != nil || notes == nil {
		return nil, nil, nil, errors.New("missing notes")
	}
	ids := make([]string, len(notes))
	for i, row := range notes {
		var n struct{ ID string }
		if json.Unmarshal(row, &n) != nil || !idPattern.MatchString(n.ID) {
			return nil, nil, nil, errors.New("invalid note")
		}
		ids[i] = n.ID
	}
	return db, notes, ids, nil
}

// Cache identifiers and digests only. A restart or an older cursor falls back to a full response.
func (s *server) rememberPrevious(path string) {
	if s.tag == "" {
		return
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return
	}
	_, notes, ids, err := split(data)
	if err != nil {
		return
	}
	if s.history == nil || len(s.history) >= 16 {
		s.history = map[string]manifest{}
	}
	hashes := manifest{}
	for i, id := range ids {
		hashes[id] = sha256.Sum256(notes[i])
	}
	s.history[s.tag] = hashes
}

func (s *server) deltaGET(w http.ResponseWriter, r *http.Request, path string) bool {
	s.mu.RLock()
	base := r.Header.Get("If-None-Match")
	hashes, ok := s.history[base]
	if !ok || base == s.tag {
		s.mu.RUnlock()
		return false
	}
	tag := s.tag
	data, err := os.ReadFile(path)
	s.mu.RUnlock()
	if err != nil {
		w.WriteHeader(500)
		return true
	}
	db, notes, ids, err := split(data)
	if err != nil {
		w.WriteHeader(500)
		return true
	}
	changed := make([]json.RawMessage, 0)
	for i, id := range ids {
		if hashes[id] != sha256.Sum256(notes[i]) {
			changed = append(changed, notes[i])
		}
	}
	db["noteOrder"], _ = json.Marshal(ids)
	db["notes"], _ = json.Marshal(changed)
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("ETag", tag)
	json.NewEncoder(w).Encode(db)
	return true
}

func expand(previous, patch []byte) ([]byte, error) {
	_, old, ids, err := split(previous)
	if err != nil {
		return nil, err
	}
	db, changed, keys, err := split(patch)
	if err != nil {
		return nil, err
	}
	var order []string
	bad := errors.New("invalid manifest")
	if json.Unmarshal(db["noteOrder"], &order) != nil || order == nil {
		return nil, bad
	}
	byID := map[string]json.RawMessage{}
	for i, k := range ids {
		byID[k] = old[i]
	}
	edits := map[string]bool{}
	for i, k := range keys {
		if edits[k] {
			return nil, bad
		}
		edits[k] = true
		byID[k] = changed[i]
	}
	rows := make([]json.RawMessage, 0, len(order))
	for _, k := range order {
		n, ok := byID[k]
		if !ok {
			return nil, bad
		}
		rows = append(rows, n)
		delete(byID, k)
		delete(edits, k)
	}
	if len(edits) != 0 {
		return nil, bad
	}
	delete(db, "noteOrder")
	db["notes"], _ = json.Marshal(rows)
	return json.Marshal(db)
}
