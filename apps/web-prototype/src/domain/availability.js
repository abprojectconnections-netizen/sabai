/**
 * Date and quantity picking rules for one bookable item (GET /catalog/items/{id}/availability).
 * `remaining` is a server snapshot (units held by unpaid bookings already subtracted); the booking request stays the authority.
 */

/** The server accepts 1-20 units per booking line. */
export const MAX_PER_BOOKING = 20;

/** Most units the customer can pick for `day` (0 when it is full). */
export function maxQuantity(day) {
  if (!day || !(day.remaining > 0)) return 0;
  return Math.min(Math.floor(day.remaining), MAX_PER_BOOKING);
}

/** Keep `keepDate` if that day still has units, otherwise the first day with units; null when nothing is left. */
export function pickDay(days, keepDate = '') {
  const open = (days || []).filter((d) => maxQuantity(d) > 0);
  return open.find((d) => d.date === keepDate) || open[0] || null;
}

/** Clamp a wanted quantity to 1..maxQuantity(day). */
export function clampQuantity(quantity, day) {
  const max = maxQuantity(day);
  if (max === 0) return 1;
  const q = Math.floor(Number(quantity) || 1);
  return Math.min(Math.max(q, 1), max);
}
