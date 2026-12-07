/**
 * Product switches decided by the owner, not by environment.
 *
 * WALLET_ENABLED: Sabai Wallet is closed (owner decision 2026-12-07, design 0004 rows 3 and 16). Refunds go back to the
 * original payment method only; the wallet screen and the "pay with wallet" option are hidden. Reopening needs a legally
 * approved consent wording and a Bank of Thailand e-Money review first.
 */
export const WALLET_ENABLED = false;
