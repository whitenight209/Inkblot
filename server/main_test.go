package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

const token = "01234567890123456789012345678901"
const id = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
const db = `{"version":1,"folders":[{"id":"` + id + `","name":"메모"}],"smart":[],"notes":[]}`

func TestSync(t *testing.T) {
	dir := t.TempDir()
	s, err := openServer(dir, token)
	if err != nil {
		t.Fatal(err)
	}
	const path = "/v1/library"
	call := func(method, url, body, tag string, want int) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, url, strings.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+token)
		if tag == "*" || method == "GET" {
			r.Header.Set("If-None-Match", tag)
		} else {
			r.Header.Set("If-Match", tag)
		}
		w := httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("%s %s got %d want %d", method, url, w.Code, want)
		}
		return w
	}
	w := httptest.NewRecorder()
	s.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
	if w.Code != 401 {
		t.Fatal(w.Code)
	}
	call("GET", path, "", "", 404)
	call("PUT", path, db, "", 428)
	tag := call("PUT", path, db, "*", 204).Header().Get("ETag")
	call("PUT", path, db, "*", 412)
	call("GET", path, "", tag, 304)
	call("PUT", path, "{}", tag, 422)
	call("PUT", path, strings.Replace(db, "메모", "new", 1), tag, 204)
	call("PUT", path, db, tag, 412)
	asset := "/v1/Assets/" + id
	call("PUT", asset, "data", "*", 204)
	call("PUT", asset, "different", "*", 412)
	call("PUT", "/v1/Assets/../Library.json", "bad", "*", 404)
	s, err = openServer(dir, token)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(call("GET", path, "", tag, 200).Body.String(), "new") || call("GET", asset, "", "", 200).Body.String() != "data" {
		t.Fatal("lost data")
	}
}
