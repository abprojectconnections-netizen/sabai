//go:build integration

package integration

import (
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/travel-super-app/backend/internal/finance/payment"
	"github.com/travel-super-app/backend/internal/finance/safety"
	"github.com/travel-super-app/backend/internal/platform/httpapi"
	"github.com/travel-super-app/backend/internal/platform/metrics"
)

func TestMetricsLabelRequestsByRouteTemplateNeverByID(t *testing.T) {
	reg := metrics.NewRegistry()
	r := gin.New()
	r.Use(httpapi.Metrics(reg))
	httpapi.RegisterRoutesWith(r, db, secret, safety.Config{PaymentProvider: "mock", SupplierMode: "mock", Environment: "dev"}, payment.Mock{Secret: "x"})
	item := uuid.NewString()
	for _, p := range []string{"/ready", "/api/v1/catalog/items/" + item + "/availability", "/no/such/path"} {
		r.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", p, nil))
	}
	w := httptest.NewRecorder()
	reg.Handler().ServeHTTP(w, httptest.NewRequest("GET", "/metrics", nil))
	out := w.Body.String()
	for _, want := range []string{
		`http_requests_total{method="GET",route="/ready",status="200"} 1`,
		`http_requests_total{method="GET",route="/api/v1/catalog/items/:id/availability",status="404"} 1`,
		`http_requests_total{method="GET",route="unmatched",status="404"} 1`,
	} {
		if !strings.Contains(out, want) {
			t.Errorf("missing %q in:\n%s", want, out)
		}
	}
	if strings.Contains(out, item) {
		t.Fatal("a concrete id leaked into metric labels")
	}
}
