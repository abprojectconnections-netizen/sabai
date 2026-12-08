package partnerportal

import (
	"database/sql"

	"github.com/gin-gonic/gin"

	"github.com/travel-super-app/backend/internal/auth"
	financeapi "github.com/travel-super-app/backend/internal/finance/api"
	"github.com/travel-super-app/backend/internal/finance/taxdoc"
)

// RegisterTaxDocuments lets a partner's owner and finance members print the commission tax invoices Sabai issued to
// that partner: GET /partner/:pid/tax-documents/:id/print (404 for any other partner's document).
func RegisterTaxDocuments(secured *gin.RouterGroup, db *sql.DB, svc *taxdoc.Service) {
	g := secured.Group("/partner")
	g.GET("/:pid/tax-documents/:id/print", auth.RequirePermission("settlement.read.own"),
		financeapi.PrintHandler(svc, func(c *gin.Context, d taxdoc.Document) bool {
			if _, err := scope(c, db, func(m Membership) bool { return m.CanFinance }); err != nil {
				return false
			}
			return d.PartnerID == c.Param("pid")
		}))
}
