import { describe, expect, it } from 'vitest';
import { clampQuantity, MAX_PER_BOOKING, maxQuantity, pickDay } from '../../src/domain/availability';

const days = [
  { date: '2030-01-10', remaining: 0, price: 100 },
  { date: '2030-01-11', remaining: 3, price: 100 },
  { date: '2030-01-12', remaining: 40, price: 120 },
];

describe('availability rules', () => {
  it('caps a day at what is left and at the server limit of 20 per line', () => {
    expect(maxQuantity(days[0])).toBe(0);
    expect(maxQuantity(days[1])).toBe(3);
    expect(maxQuantity(days[2])).toBe(MAX_PER_BOOKING);
    expect(maxQuantity(null)).toBe(0);
    expect(maxQuantity({ remaining: -1 })).toBe(0);
  });
  it('keeps the chosen day while it has units, otherwise the first open day', () => {
    expect(pickDay(days).date).toBe('2030-01-11');
    expect(pickDay(days, '2030-01-12').date).toBe('2030-01-12');
    expect(pickDay(days, '2030-01-10').date).toBe('2030-01-11'); // full: moved on
    expect(pickDay([days[0]])).toBeNull();
    expect(pickDay(undefined)).toBeNull();
  });
  it('clamps a quantity to 1..max', () => {
    expect(clampQuantity(5, days[1])).toBe(3);
    expect(clampQuantity(0, days[1])).toBe(1);
    expect(clampQuantity('2', days[1])).toBe(2);
    expect(clampQuantity(99, days[2])).toBe(20);
    expect(clampQuantity(4, days[0])).toBe(1);
  });
});
