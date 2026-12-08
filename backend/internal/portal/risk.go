package portal

import (
	"database/sql"
	"errors"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/auth"
	"github.com/travel-super-app/backend/internal/finance/faudit"
	"github.com/travel-super-app/backend/internal/finance/txopt"
	"github.com/travel-super-app/backend/internal/platform/apiresponse"
)

// Owner decision 2026-12-07 (design 0004 row 13): a partner is "high risk" when staff set it so, by judgement, with a
// recorded reason. HIGH keeps that partner's refunds out of any automatic approval. Every change is in the
// hash-chained financial audit log because it affects how money is approved.
var riskLevels = map[string]bool{"LOW": true, "MEDIUM": true, "HIGH": true}

func changePartnerRisk(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		var b struct {
			RiskLevel string `json:"risk_level"`
			Reason    string `json:"reason"`
		}
		_ = c.ShouldBindJSON(&b)
		b.RiskLevel = strings.ToUpper(strings.TrimSpace(b.RiskLevel))
		b.Reason = strings.TrimSpace(b.Reason)
		if !riskLevels[b.RiskLevel] {
			apiresponse.BadRequest(c, "risk_level must be LOW, MEDIUM or HIGH")
			return
		}
		if n := utf8.RuneCountInString(b.Reason); n < 3 || n > 255 {
			apiresponse.BadRequest(c, "reason is required (3-255 characters)")
			return
		}
		ctx := c.Request.Context()
		tx, err := db.BeginTx(ctx, txopt.Financial)
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		defer tx.Rollback()
		var current string
		err = tx.QueryRowContext(ctx, "SELECT risk_level FROM partners WHERE id = ? AND deleted_at IS NULL FOR UPDATE", c.Param("id")).Scan(&current)
		if errors.Is(err, sql.ErrNoRows) {
			apiresponse.NotFound(c, "partner not found")
			return
		}
		if err != nil {
			apiresponse.Internal(c)
			return
		}
		if current != b.RiskLevel {
			p, _ := auth.CurrentPrincipal(c)
			if _, err := tx.ExecContext(ctx, "UPDATE partners SET risk_level = ?, updated_at = ? WHERE id = ?", b.RiskLevel, time.Now().UTC(), c.Param("id")); err != nil {
				apiresponse.Internal(c)
				return
			}
			if err := faudit.Append(ctx, tx, faudit.Entry{ActorUserID: p.UserID, ActorType: "STAFF", EntityType: "partner", EntityID: c.Param("id"),
				Action: "partner.risk_level.changed", Changes: map[string]any{"from": current, "to": b.RiskLevel}, Reason: b.Reason, RequestID: c.GetString("request_id")}); err != nil {
				apiresponse.Internal(c)
				return
			}
		}
		if err := tx.Commit(); err != nil {
			apiresponse.Internal(c)
			return
		}
		apiresponse.OK(c, gin.H{"id": c.Param("id"), "risk_level": b.RiskLevel, "changed": current != b.RiskLevel})
	}
}
