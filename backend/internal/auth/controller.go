package auth

import (
	"strings"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
)

// Limits that match the columns and the hash: users.email VARCHAR(255) (254 is the longest valid address),
// user_profiles.first_name VARCHAR(100), and bcrypt's 72-byte input.
const (
	maxEmailLen         = 254
	maxPasswordBytes    = 72
	maxDisplayNameRunes = 100
)

type registerRequest struct {
	Email       string `json:"email"`
	Password    string `json:"password"`
	DisplayName string `json:"display_name"`
}
type loginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

func RegisterRoutes(group *gin.RouterGroup, service *Service) {
	group.POST("/register", register(service))
	group.POST("/login", login(service))
}

func register(service *Service) gin.HandlerFunc {
	return func(c *gin.Context) {
		var req registerRequest
		if err := c.ShouldBindJSON(&req); err != nil || !strings.Contains(req.Email, "@") || len(req.Password) < 8 {
			apiresponse.BadRequest(c, "email and a password of at least 8 characters are required")
			return
		}
		req.Email, req.DisplayName = strings.TrimSpace(req.Email), strings.TrimSpace(req.DisplayName)
		switch {
		case len(req.Email) > maxEmailLen || strings.ContainsAny(req.Email, " \t\r\n"):
			apiresponse.BadRequest(c, "email is invalid")
			return
		case len(req.Password) > maxPasswordBytes:
			// bcrypt only uses the first 72 bytes (and refuses longer input): say so instead of failing with a 500
			apiresponse.BadRequest(c, "password must be at most 72 bytes (about 24 Thai characters or 72 Latin ones)")
			return
		case utf8.RuneCountInString(req.DisplayName) > maxDisplayNameRunes:
			apiresponse.BadRequest(c, "display_name must be at most 100 characters")
			return
		}
		account, token, err := service.Register(c.Request.Context(), req.Email, req.Password, req.DisplayName)
		if err == ErrEmailTaken {
			apiresponse.BadRequest(c, err.Error())
			return
		}
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.Created(c, gin.H{"user": gin.H{"id": account.ID, "email": account.Email, "display_name": account.DisplayName}, "access_token": token, "token_type": "Bearer"})
	}
}
func login(service *Service) gin.HandlerFunc {
	return func(c *gin.Context) {
		var req loginRequest
		err := c.ShouldBindJSON(&req)
		req.Email = strings.TrimSpace(req.Email) // registration stores the trimmed address
		if err != nil || req.Email == "" || req.Password == "" {
			apiresponse.BadRequest(c, "email and password are required")
			return
		}
		token, err := service.Login(c.Request.Context(), req.Email, req.Password)
		if err == ErrInvalidCredentials {
			apiresponse.Unauthorized(c)
			return
		}
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"access_token": token, "token_type": "Bearer"})
	}
}
