/**
 * Rules for the "scan the PromptPay QR and wait" step. Only the SERVER decides whether a booking is paid: the client reads the
 * booking status (GET /bookings/{id}) and never treats a scan, a timer or a click as a payment.
 */

/** 'paid' | 'waiting' | 'failed' | 'expired' from the server's booking status and payment status. */
export function paymentOutcome(status, paymentStatus = '') {
  switch (status) {
    case 'PAID':
    case 'CONFIRMED':
    case 'COMPLETED':
      return 'paid';
    case 'PENDING_PAYMENT':
      return paymentStatus === 'FAILED' ? 'failed' : 'waiting';
    case 'CANCELLED':
    case 'EXPIRED':
      return 'expired';
    default:
      return 'failed';
  }
}

/** Whole seconds until `expiresAt` (ISO time), never negative; null when the server gave no expiry. */
export function secondsLeft(expiresAt, nowMs) {
  if (!expiresAt) return null;
  const t = Date.parse(expiresAt);
  if (Number.isNaN(t)) return null;
  return Math.max(0, Math.floor((t - nowMs) / 1000));
}

/** "m:ss" for a countdown. */
export function fmtCountdown(seconds) {
  const s = Math.max(0, Math.floor(seconds));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}
