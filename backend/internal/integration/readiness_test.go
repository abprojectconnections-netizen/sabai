//go:build integration

package integration

import (
	"database/sql"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/finance/payment"
	"github.com/travel-super-app/backend/internal/finance/safety"
	"github.com/travel-super-app/backend/internal/platform/httpapi"
)

func TestReadinessFollowsTheDatabaseButLivenessDoesNot(t *testing.T) {
	if r := call(t, "GET", "/ready", "", nil); r.Status != 200 || r.Body["status"] != "ready" {
		t.Fatalf("ready with MySQL up: %d %v", r.Status, r.Body)
	}

	// an API whose database cannot be reached: not ready, but still alive (no restart loop for a database outage)
	down, err := sql.Open("mysql", "nobody:nothing@tcp(127.0.0.1:1)/none?timeout=1s")
	if err != nil {
		t.Fatal(err)
	}
	defer down.Close()
	r := gin.New()
	httpapi.RegisterRoutesWith(r, down, secret, safety.Config{PaymentProvider: "mock", SupplierMode: "mock", Environment: "dev"}, payment.Mock{Secret: "x"})
	for path, want := range map[string]int{"/ready": 503, "/health": 200} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if w.Code != want {
			t.Errorf("%s with MySQL down = %d %s, want %d", path, w.Code, w.Body.String(), want)
		}
	}
}
