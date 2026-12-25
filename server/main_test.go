package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

const token = "01234567890123456789012345678901"
const id = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
const db = `{"version":2,"folders":[{"id":"` + id + `","name":"메모"}],"smart":[],"notes":[]}`

func TestSync(t *testing.T) {
	dir := t.TempDir()
	s, err := openServer(dir, token)
	if err != nil {
		t.Fatal(err)
	}
	const path = "/v2/library"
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
	call("GET", "/v1/library", "", "", 410)
	call("PUT", "/v1/library", db, "*", 410)
	call("PUT", path, strings.Replace(db, `"version":2`, `"version":1`, 1), "*", 422)
	call("GET", path, "", "", 404)
	call("PUT", path, db, "", 428)
	tag := call("PUT", path, db, "*", 204).Header().Get("ETag")
	call("PUT", path, db, "*", 412)
	call("GET", path, "", tag, 304)
	call("PUT", path, "{}", tag, 422)
	call("PUT", path, strings.Replace(db, "메모", "new", 1), tag, 204)
	call("PUT", path, db, tag, 412)
	asset := "/v2/Assets/" + id
	call("PUT", asset, "data", "*", 204)
	call("PUT", asset, "different", "*", 412)
	call("PUT", "/v2/Assets/../Library-v2.json", "bad", "*", 404)
	s, err = openServer(dir, token)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(call("GET", path, "", tag, 200).Body.String(), "new") || call("GET", asset, "", "", 200).Body.String() != "data" {
		t.Fatal("lost data")
	}
}

func TestDelta(t *testing.T) {
	s, err := openServer(t.TempDir(), token)
	if err != nil {
		t.Fatal(err)
	}
	invoke := func(method, path, data, tag string, code int) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, path, strings.NewReader(data))
		req.Header.Set("Authorization", "Bearer "+token)
		if method == "GET" || tag == "*" {
			req.Header.Set("If-None-Match", tag)
		} else {
			req.Header.Set("If-Match", tag)
		}
		w := httptest.NewRecorder()
		s.ServeHTTP(w, req)
		if w.Code != code {
			t.Fatalf("%s %d", method, w.Code)
		}
		return w
	}
	const a = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
	const b = "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC"
	note := func(key, body string) string {
		return `{"id":"` + key + `","folder":"` + id + `","document":{"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"` + body + `"}]}]},"updated":2,"created":1,"pinned":false,"attachments":[]}`
	}
	first := strings.Replace(db, `"notes":[]`, `"notes":[`+note(a, "unchanged")+","+note(b, "old")+"]", 1)
	tag := invoke("PUT", "/v2/library", first, "*", 204).Header().Get("ETag")
	patch := strings.Replace(db, `"notes":[]`, `"notes":[`+note(b, "new")+`],"noteOrder":["`+a+`","`+b+`"]`, 1)
	next := invoke("PUT", "/v2/delta", patch, tag, 204).Header().Get("ETag")
	invoke("PUT", "/v2/delta", patch, tag, 412)
	got := invoke("GET", "/v2/delta", "", tag, 200).Body.String()
	if strings.Contains(got, "unchanged") || !strings.Contains(got, "new") {
		t.Fatal(got)
	}
	invoke("GET", "/v2/delta", "", next, 304)
	invoke("PUT", "/v2/delta", db, next, 422)
	full := invoke("GET", "/v2/library", "", "", 200).Body.String()
	if !strings.Contains(full, "unchanged") || !strings.Contains(full, "new") {
		t.Fatal(full)
	}
}
