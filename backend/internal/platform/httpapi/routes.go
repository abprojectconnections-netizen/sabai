package httpapi

import (
	"database/sql"
	"fmt"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/admin"
	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/community"
	"github.com/travel-super-app/backend/internal/coupon"
	financeapi "github.com/travel-super-app/backend/internal/finance/api"
	"github.com/travel-super-app/backend/internal/finance/payment"
	"github.com/travel-super-app/backend/internal/finance/safety"
	"github.com/travel-super-app/backend/internal/finance/taxdoc"
	"github.com/travel-super-app/backend/internal/flags"
	"github.com/travel-super-app/backend/internal/notification"
	"github.com/travel-super-app/backend/internal/partnerportal"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
	"github.com/travel-super-app/backend/internal/platform/fieldcrypt"
	"github.com/travel-super-app/backend/internal/platform/ratelimit"
	"github.com/travel-super-app/backend/internal/platform/server"
	"github.com/travel-super-app/backend/internal/portal"
	"github.com/travel-super-app/backend/internal/review"
	"github.com/travel-super-app/backend/internal/support"
	"github.com/travel-super-app/backend/internal/tag"
	"github.com/travel-super-app/backend/internal/trip"
)

// RegisterRoutes wires the API with financial settings read from the environment (safe defaults: disabled, mock provider).
// A misconfigured PSP stops the process at start-up instead of failing on the first payment.
func RegisterRoutes(router *gin.Engine, db *sql.DB, jwtSecret string) {
	cfg := safety.FromEnv()
	provider, err := providerFromEnv(cfg)
	if err != nil {
		log.Fatalf("payment provider: %v", err)
	}
	RegisterRoutesWith(router, db, jwtSecret, cfg, provider)
}

// providerFromEnv builds the PSP adapter named by PAYMENT_PROVIDER. Unknown names are refused, never silently mocked.
func providerFromEnv(cfg safety.Config) (payment.Provider, error) {
	switch cfg.PaymentProvider {
	case "mock":
		return payment.Mock{Secret: os.Getenv("MOCK_PSP_SECRET")}, nil
	case "stripe":
		return payment.NewStripeFromEnv(os.Getenv("STRIPE_SECRET_KEY"), os.Getenv("STRIPE_WEBHOOK_SECRET"), cfg.Environment)
	}
	return nil, fmt.Errorf("unknown PAYMENT_PROVIDER %q (mock | stripe)", cfg.PaymentProvider)
}

func RegisterRoutesWith(router *gin.Engine, db *sql.DB, jwtSecret string, cfg safety.Config, provider payment.Provider) {
	// Liveness: the process answers (never touches dependencies, so a slow database does not get the pod restarted).
	router.GET("/health", func(c *gin.Context) {
		OK(c, gin.H{"status": "ok", "service": "travel-api", "timestamp": time.Now().UTC()})
	})
	// Readiness: the database answers within 2 s, otherwise 503 so a load balancer stops sending traffic here.
	router.GET("/ready", gin.WrapF(server.Ready(db)))
	v1 := router.Group("/api/v1")
	authRoutes := v1.Group("/auth")
	// Sign-in and registration are limited per client IP. AUTH_RATE_LIMIT_PER_MIN overrides the default; 0 turns it off.
	authRoutes.Use(ratelimit.New(envInt("AUTH_RATE_LIMIT_PER_MIN", 30), time.Minute).PerIPWrites())
	auth.RegisterRoutes(authRoutes, auth.NewService(db, jwtSecret))
	secured := v1.Group("")
	secured.Use(auth.Authenticate(db, jwtSecret))
	secured.GET("/me", auth.Me())
	secured.GET("/config/flags", func(c *gin.Context) { // lets a client hide the controls of a disabled feature; the server still enforces it
		all, err := flags.All(c.Request.Context(), db)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"flags": all})
	})
	financeapi.Register(v1, secured, financeapi.Deps{DB: db, Cfg: cfg, Provider: provider, OnChargeApplied: partnerportal.NotifyNewPaidBooking(db)})
	trips := secured.Group("/trips")
	trips.Use(auth.RequireRoles("CUSTOMER", "PARTNER", "STAFF", "ADMIN"))
	trip.RegisterRoutes(trips, trip.NewService(db))
	userRoles := auth.RequireRoles("CUSTOMER", "PARTNER", "STAFF", "ADMIN")
	notifications := secured.Group("/notifications")
	notifications.Use(userRoles)
	notification.RegisterRoutes(notifications, notification.NewService(db))
	reviews := secured.Group("/reviews")
	reviews.Use(userRoles)
	review.RegisterRoutes(reviews, review.NewService(db))
	communityRoutes := secured.Group("/community")
	communityRoutes.Use(userRoles, ratelimit.New(10, time.Minute).PerUserWrites()) // posts, deletes and reports share one budget
	communityRoutes.Use(flags.RequireWhen(db, "community.posting", "การโพสต์ในชุมชนถูกปิดชั่วคราว", func(c *gin.Context) bool {
		return c.Request.Method == http.MethodPost && strings.HasSuffix(c.FullPath(), "/community/posts")
	}))
	community.RegisterRoutes(communityRoutes, community.NewService(db))
	couponRoutes := secured.Group("/coupons")
	couponRoutes.Use(userRoles, ratelimit.New(10, time.Minute).PerUserWrites()) // slows down guessing coupon codes
	couponRoutes.Use(flags.RequireWhen(db, "coupons.claiming", "การเก็บคูปองถูกปิดชั่วคราว", func(c *gin.Context) bool {
		return c.Request.Method == http.MethodPost && strings.HasSuffix(c.FullPath(), "/coupons/claim")
	}))
	coupon.RegisterRoutes(couponRoutes, coupon.NewService(db))
	supportRoutes := secured.Group("/support")
	supportRoutes.Use(userRoles, ratelimit.New(10, time.Minute).PerUserWrites()) // opening tickets and replies share one budget
	support.RegisterRoutes(supportRoutes, db)
	tagRoutes := secured.Group("")
	tagRoutes.Use(userRoles)
	tag.RegisterRoutes(tagRoutes, tag.NewService(db))
	portalRoutes := secured.Group("/portal")
	portalRoutes.Use(auth.RequirePermission("portal.read"))
	portal.RegisterRoutes(portalRoutes, db)
	community.RegisterStaffRoutes(portalRoutes, community.NewService(db))
	financeapi.RegisterStaff(portalRoutes, financeapi.Deps{DB: db, Cfg: cfg, Provider: provider})
	financeapi.RegisterLists(portalRoutes, db)
	keys, err := fieldcrypt.FromEnv()
	if err != nil {
		log.Fatalf("FIELD_ENCRYPTION_KEYS: %v", err)
	}
	taxDocs := taxdoc.NewService(db, keys)
	printLinks := taxdoc.NewPrintLinks(jwtSecret)
	financeapi.RegisterTaxDocs(v1, portalRoutes, taxDocs, printLinks)
	adminRoutes := secured.Group("/admin")
	adminRoutes.Use(auth.RequirePermission("role.request", "role.approve", "role.approve.financial"))
	admin.RegisterRoutes(adminRoutes, db)
	admin.RegisterConsoleRoutes(secured.Group("/admin"), db)
	partnerportal.RegisterRoutes(secured, db)
	partnerportal.RegisterTaxDocuments(secured, db, taxDocs, printLinks)
}

// envInt reads a non-negative integer from the environment, falling back to def when it is unset or invalid.
func envInt(name string, def int) int {
	if v := os.Getenv(name); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n >= 0 {
			return n
		}
	}
	return def
}
