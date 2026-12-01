package httpapi

import "github.com/gin-gonic/gin"

// SecurityHeaders sets response headers for a JSON-only API (found missing by the ZAP scan, rules 10021 and 90004):
//   - X-Content-Type-Options: nosniff: browsers never treat a JSON body as HTML/script.
//   - Cross-Origin-Resource-Policy: same-origin: other sites cannot embed API responses with no-cors requests
//     (img/script tags). It does not affect the apps, which call the API with CORS (see CORS).
//   - Content-Security-Policy, X-Frame-Options, Referrer-Policy: nothing here is meant to render, frame or leak a URL.
//   - Cache-Control: no-store on authenticated requests, so shared caches never keep personal data. Public catalogue
//     responses keep whatever the handler sets.
func SecurityHeaders() gin.HandlerFunc {
	return func(c *gin.Context) {
		h := c.Writer.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Cross-Origin-Resource-Policy", "same-origin")
		h.Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "no-referrer")
		if c.GetHeader("Authorization") != "" && h.Get("Cache-Control") == "" {
			h.Set("Cache-Control", "no-store")
		}
		c.Next()
	}
}
