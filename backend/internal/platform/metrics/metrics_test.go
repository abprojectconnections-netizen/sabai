package metrics

import (
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

func scrape(t *testing.T, r *Registry) string {
	t.Helper()
	w := httptest.NewRecorder()
	r.Handler().ServeHTTP(w, httptest.NewRequest("GET", "/metrics", nil))
	if w.Code != 200 || !strings.HasPrefix(w.Header().Get("Content-Type"), "text/plain; version=0.0.4") {
		t.Fatalf("scrape: %d %s", w.Code, w.Header().Get("Content-Type"))
	}
	return w.Body.String()
}

func TestRequestsAndLatencyUseRouteTemplates(t *testing.T) {
	r := NewRegistry()
	r.StartRequest()("GET", "/api/v1/bookings/:id", 200, 30*time.Millisecond)
	r.StartRequest()("GET", "/api/v1/bookings/:id", 200, 2*time.Second)
	r.StartRequest()("GET", "/api/v1/bookings/:id", 404, time.Millisecond)
	r.StartRequest()("BREW", "", 404, time.Millisecond) // unknown method, unmatched path
	out := scrape(t, r)
	for _, want := range []string{
		`http_requests_total{method="GET",route="/api/v1/bookings/:id",status="200"} 2`,
		`http_requests_total{method="GET",route="/api/v1/bookings/:id",status="404"} 1`,
		`http_requests_total{method="OTHER",route="unmatched",status="404"} 1`,
		`http_request_duration_seconds_bucket{method="GET",route="/api/v1/bookings/:id",le="0.005"} 1`,
		`http_request_duration_seconds_bucket{method="GET",route="/api/v1/bookings/:id",le="0.05"} 2`,
		`http_request_duration_seconds_bucket{method="GET",route="/api/v1/bookings/:id",le="2.5"} 3`,
		`http_request_duration_seconds_bucket{method="GET",route="/api/v1/bookings/:id",le="+Inf"} 3`,
		`http_request_duration_seconds_count{method="GET",route="/api/v1/bookings/:id"} 3`,
		"http_requests_in_flight 0",
		"# TYPE http_request_duration_seconds histogram",
		"go_goroutines ",
		"process_start_time_seconds ",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("missing %q in:\n%s", want, out)
		}
	}
}

func TestInFlightAndWebhooks(t *testing.T) {
	r := NewRegistry()
	done := r.StartRequest()
	if !strings.Contains(scrape(t, r), "http_requests_in_flight 1") {
		t.Fatal("in-flight not counted")
	}
	done("POST", "/api/v1/webhooks/payments", 401, time.Millisecond)
	r.Webhook("stripe", "REJECTED_SIGNATURE")
	r.Webhook("stripe", "APPLIED")
	r.Webhook("stripe", "APPLIED")
	out := scrape(t, r)
	for _, want := range []string{"http_requests_in_flight 0", `payment_webhooks_total{provider="stripe",result="APPLIED"} 2`, `payment_webhooks_total{provider="stripe",result="REJECTED_SIGNATURE"} 1`} {
		if !strings.Contains(out, want) {
			t.Errorf("missing %q", want)
		}
	}
}

func TestLabelValuesAreEscapedAndOutputIsStable(t *testing.T) {
	r := NewRegistry()
	r.Webhook(`we"ird\`+"\n", "X")
	out := scrape(t, r)
	if !strings.Contains(out, `provider="we\"ird\\\n"`) {
		t.Fatalf("escaping:\n%s", out)
	}
	r.StartRequest()("GET", "/b", 200, 0)
	r.StartRequest()("GET", "/a", 200, 0)
	a, b := scrape(t, r), scrape(t, r)
	strip := func(s string) string { // runtime gauges change between scrapes
		var keep []string
		for _, l := range strings.Split(s, "\n") {
			if !strings.HasPrefix(l, "go_") {
				keep = append(keep, l)
			}
		}
		return strings.Join(keep, "\n")
	}
	if strip(a) != strip(b) || strings.Index(a, `route="/a"`) > strings.Index(a, `route="/b"`) {
		t.Fatal("output must be sorted and stable")
	}
}

func TestOnlyGetAndHead(t *testing.T) {
	w := httptest.NewRecorder()
	NewRegistry().Handler().ServeHTTP(w, httptest.NewRequest("POST", "/metrics", nil))
	if w.Code != 405 || w.Header().Get("Allow") != "GET, HEAD" {
		t.Fatalf("%d", w.Code)
	}
}

func TestConcurrentUse(t *testing.T) {
	r := NewRegistry()
	var wg sync.WaitGroup
	for i := 0; i < 50; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < 100; j++ {
				r.StartRequest()("GET", "/x", 200, time.Millisecond)
				r.Webhook("mock", "APPLIED")
			}
		}()
	}
	for i := 0; i < 20; i++ {
		_ = scrape(t, r)
	}
	wg.Wait()
	out := scrape(t, r)
	if !strings.Contains(out, `http_requests_total{method="GET",route="/x",status="200"} 5000`) || !strings.Contains(out, `payment_webhooks_total{provider="mock",result="APPLIED"} 5000`) {
		t.Fatal("lost updates under concurrency")
	}
}

func TestInitWebhooksStartsAtZeroAndKeepsCounts(t *testing.T) {
	r := NewRegistry()
	r.Webhook("stripe", "APPLIED")
	r.InitWebhooks("stripe", "APPLIED", "REJECTED_SIGNATURE")
	out := scrape(t, r)
	for _, want := range []string{`payment_webhooks_total{provider="stripe",result="APPLIED"} 1`, `payment_webhooks_total{provider="stripe",result="REJECTED_SIGNATURE"} 0`} {
		if !strings.Contains(out, want) {
			t.Errorf("missing %q in\n%s", want, out)
		}
	}
}
