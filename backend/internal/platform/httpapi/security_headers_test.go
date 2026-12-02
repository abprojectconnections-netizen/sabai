package httpapi

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

func serveWithHeaders(t *testing.T, auth string, handler gin.HandlerFunc) http.Header {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(CORS("http://localhost:5173"), SecurityHeaders())
	r.GET("/x", handler)
	req := httptest.NewRequest(http.MethodGet, "/x", nil)
	req.Header.Set("Origin", "http://localhost:5173")
	if auth != "" {
		req.Header.Set("Authorization", auth)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w.Header()
}

func TestSecurityHeadersOnEveryResponse(t *testing.T) {
	h := serveWithHeaders(t, "", func(c *gin.Context) { c.JSON(200, gin.H{"ok": true}) })
	want := map[string]string{
		"X-Content-Type-Options":       "nosniff",
		"Cross-Origin-Resource-Policy": "same-origin",
		"Content-Security-Policy":      "default-src 'none'; frame-ancestors 'none'",
		"X-Frame-Options":              "DENY",
		"Referrer-Policy":              "no-referrer",
		// the web app still reads the response: CORS is unchanged
		"Access-Control-Allow-Origin": "http://localhost:5173",
	}
	for k, v := range want {
		if got := h.Get(k); got != v {
			t.Errorf("%s = %q, want %q", k, got, v)
		}
	}
	if h.Get("Cache-Control") != "" {
		t.Errorf("anonymous responses keep the handler's caching, got %q", h.Get("Cache-Control"))
	}
}

func TestAuthenticatedResponsesAreNotStored(t *testing.T) {
	if got := serveWithHeaders(t, "Bearer x", func(c *gin.Context) { c.JSON(200, gin.H{}) }).Get("Cache-Control"); got != "no-store" {
		t.Fatalf("Cache-Control = %q, want no-store", got)
	}
	// a handler that sets its own policy before the middleware runs is not overridden
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) { c.Header("Cache-Control", "private, max-age=60"); c.Next() }, SecurityHeaders())
	r.GET("/x", func(c *gin.Context) { c.Status(204) })
	req := httptest.NewRequest(http.MethodGet, "/x", nil)
	req.Header.Set("Authorization", "Bearer x")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if got := w.Header().Get("Cache-Control"); got != "private, max-age=60" {
		t.Fatalf("Cache-Control = %q", got)
	}
}
