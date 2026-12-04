package httpapi

import (
	"net/http"
	"regexp"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

type envelope struct {
	Data      any        `json:"data,omitempty"`
	Error     *errorBody `json:"error,omitempty"`
	RequestID string     `json:"request_id"`
}

type errorBody struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

// A client may send its own X-Request-ID so its logs and ours line up, but only a short, plain one: the value is
// stored in VARCHAR(64) columns (audit_logs, booking_status_histories, ...) and echoed in a response header. Anything
// else is replaced by a fresh UUID, so an odd header can never fail a write or end up in a header or a log line.
var clientRequestID = regexp.MustCompile(`^[A-Za-z0-9._:-]{1,64}$`)

func RequestID() gin.HandlerFunc {
	return func(c *gin.Context) {
		requestID := c.GetHeader("X-Request-ID")
		if !clientRequestID.MatchString(requestID) {
			requestID = uuid.NewString()
		}
		c.Set("request_id", requestID)
		c.Header("X-Request-ID", requestID)
		c.Next()
	}
}

func OK(c *gin.Context, data any) {
	c.JSON(http.StatusOK, envelope{Data: data, RequestID: c.GetString("request_id")})
}
func Created(c *gin.Context, data any) {
	c.JSON(http.StatusCreated, envelope{Data: data, RequestID: c.GetString("request_id")})
}
func BadRequest(c *gin.Context, message string) {
	c.JSON(http.StatusBadRequest, envelope{Error: &errorBody{Code: "VALIDATION_ERROR", Message: message}, RequestID: c.GetString("request_id")})
}
