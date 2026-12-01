package httpapi

import (
	"time"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/platform/metrics"
)

// Metrics records every request in reg under its route TEMPLATE (c.FullPath(), e.g. "/api/v1/bookings/:id"), so ids and
// personal data never become label values. Requests that matched no route are counted as "unmatched".
func Metrics(reg *metrics.Registry) gin.HandlerFunc {
	return func(c *gin.Context) {
		done := reg.StartRequest()
		start := time.Now()
		c.Next()
		done(c.Request.Method, c.FullPath(), c.Writer.Status(), time.Since(start))
	}
}
