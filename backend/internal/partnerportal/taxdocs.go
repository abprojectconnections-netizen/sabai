package partnerportal

import (
	"database/sql"

	"github.com/gin-gonic/gin"

	"github.com/travel-super-app/backend/internal/auth"
	financeapi "github.com/travel-super-app/backend/internal/finance/api"
	"github.com/travel-super-app/backend/internal/finance/taxdoc"
)

// RegisterTaxDocuments lets a partner's owner and finance members print the commission tax invoices Sabai issued to
// that partner: GET /partner/:pid/tax-documents/:id/print, or a short-lived browser link from
// POST /partner/:pid/tax-documents/:id/print-link (404 for any other partner's document).
func RegisterTaxDocuments(secured *gin.RouterGroup, db *sql.DB, svc *taxdoc.Service, links taxdoc.PrintLinks) {
	g := secured.Group("/partner")
	own := func(c *gin.Context, d taxdoc.Document) bool {
		if _, err := scope(c, db, func(m Membership) bool { return m.CanFinance }); err != nil {
			return false
		}
		return d.PartnerID == c.Param("pid")
	}
	g.GET("/:pid/tax-documents/:id/print", auth.RequirePermission("settlement.read.own"), financeapi.PrintHandler(svc, own))
	g.POST("/:pid/tax-documents/:id/print-link", auth.RequirePermission("settlement.read.own"), financeapi.PrintLinkHandler(svc, links, own))
}
