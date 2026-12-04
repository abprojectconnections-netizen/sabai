package httpapi

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

func TestRequestIDKeepsOnlyShortPlainClientIDs(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(RequestID())
	r.GET("/x", func(c *gin.Context) { c.String(http.StatusOK, c.GetString("request_id")) })
	get := func(h string) string {
		req := httptest.NewRequest(http.MethodGet, "/x", nil)
		if h != "" {
			req.Header.Set("X-Request-ID", h)
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		if w.Body.String() != w.Header().Get("X-Request-ID") {
			t.Fatalf("context %q and header %q differ", w.Body.String(), w.Header().Get("X-Request-ID"))
		}
		return w.Body.String()
	}
	for _, keep := range []string{"abc-123", "7b0f6c1e-1f7a-4a59-9a3e-1c1f0f1d2e3f", "trace:span.1_2", strings.Repeat("a", 64)} {
		if got := get(keep); got != keep {
			t.Errorf("%q replaced by %q", keep, got)
		}
	}
	for _, bad := range []string{"", strings.Repeat("a", 65), "has space", "a\\nb", "<script>", "ไทย"} {
		got := get(bad)
		if got == bad {
			t.Errorf("%q was kept", bad)
		}
		if _, err := uuid.Parse(got); err != nil {
			t.Errorf("%q -> %q, want a fresh UUID", bad, got)
		}
	}
}
