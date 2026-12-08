package api

import (
	"errors"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/finance/taxdoc"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
	"github.com/travel-super-app/backend/internal/platform/fieldcrypt"
)

// PrintCSP lets the printable tax document use its own inline styles and nothing else.
const PrintCSP = "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'"

// RegisterTaxDocs mounts legal-entity management and commission tax invoices on /portal (design 0006).
func RegisterTaxDocs(public, portal *gin.RouterGroup, svc *taxdoc.Service, links taxdoc.PrintLinks) {
	manage := auth.RequirePermission("legal_entity.manage")
	entityErr := func(c *gin.Context, err error, ok func()) {
		switch {
		case err == nil:
			ok()
		case errors.Is(err, taxdoc.ErrNotFound):
			apiresponse.NotFound(c, "not found")
		case errors.Is(err, taxdoc.ErrSoD):
			apiresponse.ForbiddenWith(c, err.Error())
		case errors.Is(err, taxdoc.ErrNotVerified):
			apiresponse.Conflict(c, err.Error())
		case errors.Is(err, fieldcrypt.ErrNoKey), errors.Is(err, fieldcrypt.ErrCorrupt):
			apiresponse.FeatureDisabled(c, "tax IDs cannot be stored or read: the field encryption key is not configured")
		default:
			apiresponse.Internal(c)
		}
	}
	bind := func(c *gin.Context) (taxdoc.EntityInput, bool) {
		var in taxdoc.EntityInput
		if err := c.ShouldBindJSON(&in); err != nil {
			apiresponse.BadRequest(c, "legal_name, tax_id, registered_address are required")
			return in, false
		}
		if msg, ok := in.Normalize(); !ok {
			apiresponse.BadRequest(c, msg)
			return in, false
		}
		return in, true
	}
	portal.GET("/legal-entities/platform", manage, func(c *gin.Context) {
		e, err := svc.Platform(c.Request.Context())
		entityErr(c, err, func() { apiresponse.OK(c, e) })
	})
	portal.PUT("/legal-entities/platform", manage, func(c *gin.Context) {
		in, ok := bind(c)
		if !ok {
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		e, err := svc.SetPlatform(c.Request.Context(), p.UserID, in)
		entityErr(c, err, func() { apiresponse.OK(c, e) })
	})
	portal.GET("/partners/:id/legal-entity", manage, func(c *gin.Context) {
		e, err := svc.OfPartner(c.Request.Context(), c.Param("id"))
		entityErr(c, err, func() { apiresponse.OK(c, e) })
	})
	portal.PUT("/partners/:id/legal-entity", manage, func(c *gin.Context) {
		in, ok := bind(c)
		if !ok {
			return
		}
		p, _ := auth.CurrentPrincipal(c)
		e, err := svc.SetPartner(c.Request.Context(), p.UserID, c.Param("id"), in)
		entityErr(c, err, func() { apiresponse.OK(c, e) })
	})
	portal.POST("/legal-entities/:id/verify", manage, func(c *gin.Context) {
		p, _ := auth.CurrentPrincipal(c)
		e, err := svc.Verify(c.Request.Context(), p.UserID, c.Param("id"))
		entityErr(c, err, func() { apiresponse.OK(c, e) })
	})

	portal.POST("/settlements/:id/commission-invoice", auth.RequirePermission("tax_document.issue"), func(c *gin.Context) {
		p, _ := auth.CurrentPrincipal(c)
		id, created, err := svc.IssueCommissionInvoice(c.Request.Context(), p.UserID, c.Param("id"))
		switch {
		case err == nil:
			d, err := svc.Load(c.Request.Context(), id, false)
			if err != nil {
				apiresponse.Internal(c)
				return
			}
			if created {
				apiresponse.Created(c, d)
			} else {
				apiresponse.OK(c, d)
			}
		case errors.Is(err, taxdoc.ErrBatchNotFound):
			apiresponse.NotFound(c, err.Error())
		case errors.Is(err, taxdoc.ErrBatchNotPaid), errors.Is(err, taxdoc.ErrNothingToInvoice), errors.Is(err, taxdoc.ErrIssuerNotReady),
			errors.Is(err, taxdoc.ErrRecipientNotReady), errors.Is(err, taxdoc.ErrNoVATRate):
			apiresponse.Conflict(c, err.Error())
		default:
			apiresponse.Internal(c)
		}
	})
	read := auth.RequirePermission("tax_document.issue", "settlement.review", "settlement.approve", "audit.read")
	portal.GET("/tax-documents/:id", read, func(c *gin.Context) {
		d, err := svc.Load(c.Request.Context(), c.Param("id"), false)
		entityErr(c, err, func() { apiresponse.OK(c, d) })
	})
	portal.GET("/tax-documents/:id/print", read, PrintHandler(svc, func(*gin.Context, taxdoc.Document) bool { return true }))
	portal.POST("/tax-documents/:id/print-link", read, PrintLinkHandler(svc, links, func(*gin.Context, taxdoc.Document) bool { return true }))
	// Opened by a browser, which has no app sign-in: the short-lived signature is the authorisation.
	public.GET("/print/tax-documents/:id", func(c *gin.Context) {
		if !links.Valid(c.Param("id"), c.Query("exp"), c.Query("sig"), time.Now()) {
			apiresponse.ForbiddenWith(c, "this print link is invalid or has expired; open the document again from the app")
			return
		}
		PrintHandler(svc, func(*gin.Context, taxdoc.Document) bool { return true })(c)
	})
}

// PrintLinkHandler answers {path, expires_at}: a link (relative to /api/v1) that opens the printable document in a
// browser for PrintLinkTTL, when allowed(document) holds (404 otherwise).
func PrintLinkHandler(svc *taxdoc.Service, links taxdoc.PrintLinks, allowed func(*gin.Context, taxdoc.Document) bool) gin.HandlerFunc {
	return func(c *gin.Context) {
		d, err := svc.Load(c.Request.Context(), c.Param("id"), false)
		switch {
		case errors.Is(err, taxdoc.ErrNotFound):
			apiresponse.NotFound(c, "not found")
			return
		case err != nil:
			apiresponse.Internal(c)
			return
		}
		if !allowed(c, d) {
			if !c.Writer.Written() {
				apiresponse.NotFound(c, "not found")
			}
			return
		}
		path, exp := links.Path(d.ID, time.Now())
		apiresponse.OK(c, gin.H{"path": path, "expires_at": exp})
	}
}

// PrintHandler answers the printable HTML of a commission invoice when allowed(document) holds (404 otherwise).
func PrintHandler(svc *taxdoc.Service, allowed func(*gin.Context, taxdoc.Document) bool) gin.HandlerFunc {
	return func(c *gin.Context) {
		d, err := svc.Load(c.Request.Context(), c.Param("id"), true)
		switch {
		case errors.Is(err, taxdoc.ErrNotFound):
			apiresponse.NotFound(c, "not found")
			return
		case errors.Is(err, fieldcrypt.ErrNoKey), errors.Is(err, fieldcrypt.ErrCorrupt):
			apiresponse.FeatureDisabled(c, "the document cannot be printed: the field encryption key is not configured")
			return
		case err != nil:
			apiresponse.Internal(c)
			return
		}
		if !allowed(c, d) {
			if !c.Writer.Written() {
				apiresponse.NotFound(c, "not found")
			}
			return
		}
		html, err := taxdoc.RenderHTML(d)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		c.Header("Content-Security-Policy", PrintCSP)
		c.Header("Cache-Control", "no-store")
		c.Data(http.StatusOK, "text/html; charset=utf-8", html)
	}
}
