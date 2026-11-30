import { describe, expect, it } from 'vitest';
import { fmtCountdown, paymentOutcome, secondsLeft } from '../../src/domain/paymentWait';

describe('payment wait rules', () => {
  it('only server statuses decide the outcome', () => {
    expect(paymentOutcome('PAID')).toBe('paid');
    expect(paymentOutcome('CONFIRMED')).toBe('paid');
    expect(paymentOutcome('COMPLETED')).toBe('paid');
    expect(paymentOutcome('PENDING_PAYMENT')).toBe('waiting');
    expect(paymentOutcome('PENDING_PAYMENT', 'PENDING')).toBe('waiting');
    expect(paymentOutcome('PENDING_PAYMENT', 'FAILED')).toBe('failed');
    expect(paymentOutcome('CANCELLED')).toBe('expired');
    expect(paymentOutcome('EXPIRED')).toBe('expired');
    expect(paymentOutcome('SOMETHING_NEW')).toBe('failed');
  });
  it('counts down to the server expiry, never below zero', () => {
    const now = Date.parse('2030-01-10T10:00:00Z');
    expect(secondsLeft('2030-01-10T10:15:00Z', now)).toBe(900);
    expect(secondsLeft('2030-01-10T09:59:00Z', now)).toBe(0);
    expect(secondsLeft('', now)).toBeNull();
    expect(secondsLeft('not a date', now)).toBeNull();
    expect(fmtCountdown(900)).toBe('15:00');
    expect(fmtCountdown(65)).toBe('1:05');
    expect(fmtCountdown(-3)).toBe('0:00');
  });
});
