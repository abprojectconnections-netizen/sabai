// Package metrics keeps a few counters and histograms and serves them in the Prometheus text format (version 0.0.4).
// Standard library only. Labels are low-cardinality by design: HTTP routes are templates ("/api/v1/bookings/:id"), never
// raw paths, so ids and personal data never become label values.
package metrics

import (
	"fmt"
	"io"
	"net/http"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Buckets for request latency, in seconds.
var Buckets = []float64{0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10}

var knownMethods = map[string]bool{"GET": true, "POST": true, "PUT": true, "PATCH": true, "DELETE": true, "HEAD": true, "OPTIONS": true}

type histogram struct {
	counts []uint64 // per bucket (not cumulative)
	sum    float64
	count  uint64
}

// Registry holds the application's metrics. Safe for concurrent use.
type Registry struct {
	mu       sync.Mutex
	requests map[[3]string]uint64     // method, route, status
	latency  map[[2]string]*histogram // method, route
	webhooks map[[2]string]uint64     // provider, result
	inFlight int64
	started  time.Time
}

func NewRegistry() *Registry {
	return &Registry{requests: map[[3]string]uint64{}, latency: map[[2]string]*histogram{}, webhooks: map[[2]string]uint64{}, started: time.Now()}
}

// Default is the process-wide registry used by the API.
var Default = NewRegistry()

// RouteOrUnmatched normalises a route template; requests that matched no route share one label value.
func RouteOrUnmatched(route string) string {
	if route == "" {
		return "unmatched"
	}
	return route
}

func normMethod(m string) string {
	if knownMethods[m] {
		return m
	}
	return "OTHER"
}

// StartRequest marks a request in flight; call the returned function exactly once when it ends.
func (r *Registry) StartRequest() func(method, route string, status int, d time.Duration) {
	r.mu.Lock()
	r.inFlight++
	r.mu.Unlock()
	return func(method, route string, status int, d time.Duration) {
		method, route = normMethod(method), RouteOrUnmatched(route)
		r.mu.Lock()
		defer r.mu.Unlock()
		r.inFlight--
		r.requests[[3]string{method, route, strconv.Itoa(status)}]++
		h := r.latency[[2]string{method, route}]
		if h == nil {
			h = &histogram{counts: make([]uint64, len(Buckets))}
			r.latency[[2]string{method, route}] = h
		}
		s := d.Seconds()
		for i, b := range Buckets {
			if s <= b {
				h.counts[i]++
				break
			}
		}
		h.sum += s
		h.count++
	}
}

// Webhook counts one processed payment webhook by provider and result (APPLIED, REJECTED_SIGNATURE, ...).
func (r *Registry) Webhook(provider, result string) {
	r.mu.Lock()
	r.webhooks[[2]string{provider, result}]++
	r.mu.Unlock()
}

// InitWebhooks exposes payment_webhooks_total at 0 for each result before the first webhook arrives. Prometheus'
// increase() needs a previous sample, so without this the FIRST rejected webhook after a start would never alert.
func (r *Registry) InitWebhooks(provider string, results ...string) {
	r.mu.Lock()
	for _, res := range results {
		k := [2]string{provider, res}
		if _, ok := r.webhooks[k]; !ok {
			r.webhooks[k] = 0
		}
	}
	r.mu.Unlock()
}

func esc(v string) string {
	return strings.NewReplacer(`\`, `\\`, `"`, `\"`, "\n", `\n`).Replace(v)
}

func fmtFloat(f float64) string { return strconv.FormatFloat(f, 'g', -1, 64) }

// WriteTo writes every metric in the Prometheus text format, in a stable order.
func (r *Registry) WriteTo(w io.Writer) (int64, error) {
	var b strings.Builder
	r.mu.Lock()
	b.WriteString("# HELP http_requests_total HTTP requests by method, route template and status.\n# TYPE http_requests_total counter\n")
	reqKeys := make([][3]string, 0, len(r.requests))
	for k := range r.requests {
		reqKeys = append(reqKeys, k)
	}
	sort.Slice(reqKeys, func(i, j int) bool { return strings.Join(reqKeys[i][:], "\x00") < strings.Join(reqKeys[j][:], "\x00") })
	for _, k := range reqKeys {
		fmt.Fprintf(&b, "http_requests_total{method=\"%s\",route=\"%s\",status=\"%s\"} %d\n", esc(k[0]), esc(k[1]), k[2], r.requests[k])
	}
	b.WriteString("# HELP http_request_duration_seconds HTTP request latency by method and route template.\n# TYPE http_request_duration_seconds histogram\n")
	latKeys := make([][2]string, 0, len(r.latency))
	for k := range r.latency {
		latKeys = append(latKeys, k)
	}
	sort.Slice(latKeys, func(i, j int) bool { return latKeys[i][0]+"\x00"+latKeys[i][1] < latKeys[j][0]+"\x00"+latKeys[j][1] })
	for _, k := range latKeys {
		h := r.latency[k]
		labels := fmt.Sprintf("method=\"%s\",route=\"%s\"", esc(k[0]), esc(k[1]))
		var cum uint64
		for i, bound := range Buckets {
			cum += h.counts[i]
			fmt.Fprintf(&b, "http_request_duration_seconds_bucket{%s,le=\"%s\"} %d\n", labels, fmtFloat(bound), cum)
		}
		fmt.Fprintf(&b, "http_request_duration_seconds_bucket{%s,le=\"+Inf\"} %d\n", labels, h.count)
		fmt.Fprintf(&b, "http_request_duration_seconds_sum{%s} %s\n", labels, fmtFloat(h.sum))
		fmt.Fprintf(&b, "http_request_duration_seconds_count{%s} %d\n", labels, h.count)
	}
	fmt.Fprintf(&b, "# HELP http_requests_in_flight HTTP requests being served.\n# TYPE http_requests_in_flight gauge\nhttp_requests_in_flight %d\n", r.inFlight)
	b.WriteString("# HELP payment_webhooks_total Payment webhooks processed, by provider and result.\n# TYPE payment_webhooks_total counter\n")
	whKeys := make([][2]string, 0, len(r.webhooks))
	for k := range r.webhooks {
		whKeys = append(whKeys, k)
	}
	sort.Slice(whKeys, func(i, j int) bool { return whKeys[i][0]+"\x00"+whKeys[i][1] < whKeys[j][0]+"\x00"+whKeys[j][1] })
	for _, k := range whKeys {
		fmt.Fprintf(&b, "payment_webhooks_total{provider=\"%s\",result=\"%s\"} %d\n", esc(k[0]), esc(k[1]), r.webhooks[k])
	}
	started := r.started
	r.mu.Unlock()

	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)
	fmt.Fprintf(&b, "# HELP go_goroutines Goroutines that currently exist.\n# TYPE go_goroutines gauge\ngo_goroutines %d\n", runtime.NumGoroutine())
	fmt.Fprintf(&b, "# HELP go_memstats_heap_alloc_bytes Heap bytes allocated and in use.\n# TYPE go_memstats_heap_alloc_bytes gauge\ngo_memstats_heap_alloc_bytes %d\n", ms.HeapAlloc)
	fmt.Fprintf(&b, "# HELP process_start_time_seconds Start time of the process (Unix seconds).\n# TYPE process_start_time_seconds gauge\nprocess_start_time_seconds %d\n", started.Unix())
	n, err := io.WriteString(w, b.String())
	return int64(n), err
}

// Handler serves the registry at GET (and HEAD) only.
func (r *Registry) Handler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.Method != http.MethodGet && req.Method != http.MethodHead {
			w.Header().Set("Allow", "GET, HEAD")
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		_, _ = r.WriteTo(w)
	})
}
