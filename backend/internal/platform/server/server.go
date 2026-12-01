// Package server runs the HTTP API with production-safe defaults: timeouts against slow clients, graceful shutdown on
// SIGTERM (in-flight requests such as payment webhooks finish), a readiness handler that checks the database, and a
// self-probe so a distroless container can be health-checked without curl. Standard library only.
package server

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"time"
)

// Timeouts. ReadHeaderTimeout closes slow-header (slowloris) connections; WriteTimeout must exceed the slowest handler
// (PSP calls use a 20 s client timeout).
const (
	ReadHeaderTimeout = 10 * time.Second
	ReadTimeout       = 30 * time.Second
	WriteTimeout      = 60 * time.Second
	IdleTimeout       = 120 * time.Second
	// ShutdownTimeout is how long in-flight requests get after SIGTERM. Keep the orchestrator's grace period above it
	// (Kubernetes terminationGracePeriodSeconds, `docker stop -t`).
	ShutdownTimeout = 25 * time.Second
	// ReadyTimeout bounds the database check of one readiness request.
	ReadyTimeout = 2 * time.Second
)

// New returns an http.Server for handler on addr with the timeouts above.
func New(addr string, handler http.Handler) *http.Server {
	return &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: ReadHeaderTimeout,
		ReadTimeout:       ReadTimeout,
		WriteTimeout:      WriteTimeout,
		IdleTimeout:       IdleTimeout,
	}
}

// Serve serves on ln until ctx is cancelled, then stops accepting connections and waits up to shutdownTimeout for
// in-flight requests. It returns nil after a clean shutdown.
func Serve(ctx context.Context, srv *http.Server, ln net.Listener, shutdownTimeout time.Duration) error {
	errc := make(chan error, 1)
	go func() { errc <- srv.Serve(ln) }()
	select {
	case err := <-errc:
		return err // could not serve at all
	case <-ctx.Done():
	}
	sctx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()
	if err := srv.Shutdown(sctx); err != nil {
		_ = srv.Close()
		return fmt.Errorf("graceful shutdown: %w", err)
	}
	if err := <-errc; err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

// Pinger is what readiness needs from the database (*sql.DB satisfies it).
type Pinger interface {
	PingContext(ctx context.Context) error
}

// Ready answers 200 {"status":"ready"} when the database answers within ReadyTimeout, otherwise 503
// {"status":"not_ready"}. It never returns error details (they can contain hosts or user names).
func Ready(db Pinger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), ReadyTimeout)
		defer cancel()
		status, body := http.StatusOK, "ready"
		if db == nil || db.PingContext(ctx) != nil {
			status, body = http.StatusServiceUnavailable, "not_ready"
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(map[string]string{"status": body})
	}
}

// Probe performs one GET and returns nil on a 2xx answer. Used by `travel-api -healthcheck` (container health checks).
func Probe(url string, timeout time.Duration) error {
	c := &http.Client{Timeout: timeout}
	res, err := c.Get(url)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode/100 != 2 {
		return fmt.Errorf("%s answered %d", url, res.StatusCode)
	}
	return nil
}
