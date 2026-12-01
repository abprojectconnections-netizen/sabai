package server

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type fakeDB struct{ err error }

func (f fakeDB) PingContext(ctx context.Context) error {
	if f.err != nil {
		return f.err
	}
	return ctx.Err()
}

type slowDB struct{}

func (slowDB) PingContext(ctx context.Context) error { <-ctx.Done(); return ctx.Err() }

func TestReadyReportsTheDatabaseWithoutLeakingDetails(t *testing.T) {
	cases := []struct {
		name   string
		db     Pinger
		status int
		body   string
	}{
		{"up", fakeDB{}, 200, "ready"},
		{"down", fakeDB{err: errors.New("dial tcp 10.0.0.5:3306: connect: connection refused (user travel)")}, 503, "not_ready"},
		{"none", nil, 503, "not_ready"},
	}
	for _, c := range cases {
		w := httptest.NewRecorder()
		Ready(c.db)(w, httptest.NewRequest("GET", "/ready", nil))
		var got map[string]string
		_ = json.Unmarshal(w.Body.Bytes(), &got)
		if w.Code != c.status || got["status"] != c.body || len(got) != 1 {
			t.Errorf("%s: %d %s", c.name, w.Code, w.Body.String())
		}
		if strings.Contains(w.Body.String(), "10.0.0.5") || w.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s: leaks details or is cacheable", c.name)
		}
	}
}

func TestReadyGivesUpOnAHangingDatabase(t *testing.T) {
	start := time.Now()
	w := httptest.NewRecorder()
	Ready(slowDB{})(w, httptest.NewRequest("GET", "/ready", nil))
	if w.Code != 503 || time.Since(start) > ReadyTimeout+time.Second {
		t.Fatalf("%d after %v", w.Code, time.Since(start))
	}
}

func TestNewSetsTimeouts(t *testing.T) {
	s := New(":0", http.NotFoundHandler())
	if s.ReadHeaderTimeout == 0 || s.ReadTimeout == 0 || s.WriteTimeout == 0 || s.IdleTimeout == 0 || s.WriteTimeout <= 20*time.Second {
		t.Fatalf("timeouts: %+v", s)
	}
}

// An in-flight request (think: a payment webhook) finishes during shutdown; new connections are refused after it.
func TestServeFinishesInFlightRequestsOnShutdown(t *testing.T) {
	started := make(chan struct{})
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		close(started)
		time.Sleep(300 * time.Millisecond)
		_, _ = io.WriteString(w, "done")
	})
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	url := "http://" + ln.Addr().String()
	ctx, cancel := context.WithCancel(context.Background())
	served := make(chan error, 1)
	go func() { served <- Serve(ctx, New("", h), ln, 5*time.Second) }()

	got := make(chan string, 1)
	go func() {
		res, err := http.Get(url)
		if err != nil {
			got <- "error: " + err.Error()
			return
		}
		b, _ := io.ReadAll(res.Body)
		res.Body.Close()
		got <- string(b)
	}()
	<-started
	cancel() // SIGTERM while the request is running
	if body := <-got; body != "done" {
		t.Fatalf("in-flight request was cut: %q", body)
	}
	if err := <-served; err != nil {
		t.Fatalf("serve: %v", err)
	}
	if _, err := (&http.Client{Timeout: time.Second}).Get(url); err == nil {
		t.Fatal("still accepting connections after shutdown")
	}
}

func TestServeGivesUpAfterTheShutdownTimeout(t *testing.T) {
	block := make(chan struct{})
	defer close(block)
	started := make(chan struct{})
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { close(started); <-block })
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	ctx, cancel := context.WithCancel(context.Background())
	served := make(chan error, 1)
	go func() { served <- Serve(ctx, New("", h), ln, 100*time.Millisecond) }()
	go func() { _, _ = http.Get("http://" + ln.Addr().String()) }()
	<-started
	cancel()
	select {
	case err := <-served:
		if err == nil {
			t.Fatal("a shutdown that timed out must be reported")
		}
	case <-time.After(3 * time.Second):
		t.Fatal("Serve did not return after the shutdown timeout")
	}
}

func TestProbe(t *testing.T) {
	ok := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(200) }))
	defer ok.Close()
	down := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(503) }))
	defer down.Close()
	if err := Probe(ok.URL, time.Second); err != nil {
		t.Fatal(err)
	}
	if err := Probe(down.URL, time.Second); err == nil {
		t.Fatal("503 must fail the probe")
	}
	if err := Probe("http://127.0.0.1:1", 500*time.Millisecond); err == nil {
		t.Fatal("no server must fail the probe")
	}
}
