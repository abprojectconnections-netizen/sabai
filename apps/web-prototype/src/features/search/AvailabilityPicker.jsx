import { useCallback, useEffect, useState } from 'react';
import { Minus, Plus } from 'lucide-react';
import { clampQuantity, maxQuantity, pickDay } from '../../domain/availability';
import { fmtDate } from '../../domain/dates';
import { describeApiErrorTh } from '../../repositories/errors';

/**
 * Date and quantity picker fed by `load()` (repository catalog.availability). Reports the current choice through
 * `onChange({ day, quantity } | null)`; null means nothing can be booked (loading, error, or no day with units).
 * Counts are a snapshot: the booking request stays the authority. Remounting (coming back to the screen) reloads.
 */
export function AvailabilityPicker({ load, onChange }) {
  const [state, setState] = useState({ status: 'loading', days: [], error: '' });
  const [selectedDate, setSelectedDate] = useState('');
  const [quantity, setQuantity] = useState(1);

  const fetchDays = useCallback(async (keepDate) => {
    setState((s) => ({ ...s, status: 'loading', error: '' }));
    try {
      const days = await load();
      const day = pickDay(days, keepDate);
      setState({ status: 'ready', days, error: '' });
      setSelectedDate(day ? day.date : '');
      setQuantity((q) => clampQuantity(q, day));
    } catch (e) {
      setState({ status: 'error', days: [], error: describeApiErrorTh(e) });
    }
  }, [load]);

  useEffect(() => { fetchDays(''); }, [fetchDays]);

  const day = state.status === 'ready' ? state.days.find((d) => d.date === selectedDate && maxQuantity(d) > 0) || null : null;
  const max = maxQuantity(day);
  useEffect(() => { onChange(day ? { day, quantity } : null); }, [day, quantity, onChange]);

  const select = (d) => { setSelectedDate(d.date); setQuantity((q) => clampQuantity(q, d)); };
  const stepBtn = (disabled) => ({ width: 36, height: 36, borderRadius: 999, border: '1.5px solid var(--border)', background: 'var(--surface)', display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: disabled ? 'default' : 'pointer', opacity: disabled ? 0.4 : 1 });

  return (
    <section aria-label="เลือกวันและจำนวน" style={{ marginTop: 20, display: 'flex', flexDirection: 'column', gap: 12 }}>
      <p style={{ fontSize: 13.5, fontWeight: 700 }}>เลือกวันที่ใช้บริการ</p>
      {state.status === 'loading' && state.days.length === 0 && <p role="status" style={{ fontSize: 12.5, color: 'var(--ink-soft)' }}>กำลังโหลดวันที่ว่าง...</p>}
      {state.status === 'error' && (
        <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
          <p role="alert" style={{ flex: 1, fontSize: 12.5, fontWeight: 600, color: 'var(--danger)' }}>{state.error}</p>
          <button onClick={() => fetchDays(selectedDate)} style={{ border: 'none', background: 'transparent', color: 'var(--pine)', fontWeight: 700, fontSize: 13, cursor: 'pointer' }}>ลองอีกครั้ง</button>
        </div>
      )}
      {state.status === 'ready' && state.days.length === 0 && <p style={{ fontSize: 12.5, color: 'var(--ink-soft)' }}>ยังไม่มีวันที่เปิดขายในช่วงนี้</p>}
      {state.days.length > 0 && (
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
          {state.days.map((d) => {
            const full = maxQuantity(d) === 0;
            const active = d.date === selectedDate && !full;
            return (
              <button key={d.date} type="button" aria-pressed={active} disabled={full} onClick={() => select(d)}
                aria-label={`${fmtDate(d.date)} ${full ? 'เต็ม' : `เหลือ ${d.remaining}`}`}
                style={{ padding: '8px 12px', borderRadius: 14, textAlign: 'center', minWidth: 76, cursor: full ? 'default' : 'pointer',
                  border: active ? '1.5px solid var(--pine)' : '1.5px solid var(--border)', background: active ? 'var(--pine)' : 'var(--surface)',
                  color: active ? '#fff' : full ? 'var(--ink-soft)' : 'var(--ink)', opacity: full ? 0.55 : 1 }}>
                <span style={{ display: 'block', fontSize: 12.5, fontWeight: 700 }}>{fmtDate(d.date)}</span>
                <span style={{ display: 'block', fontSize: 11 }}>{full ? 'เต็ม' : `เหลือ ${d.remaining}`}</span>
              </button>
            );
          })}
        </div>
      )}
      {day && (
        <>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
            <p style={{ fontSize: 13.5, fontWeight: 700 }}>จำนวน</p>
            <div style={{ display: 'flex', alignItems: 'center', gap: 16 }}>
              <button type="button" aria-label="ลดจำนวน" disabled={quantity <= 1} onClick={() => setQuantity((q) => clampQuantity(q - 1, day))} style={stepBtn(quantity <= 1)}><Minus size={16} color="var(--ink)" /></button>
              <span data-testid="quantity" className="font-display" style={{ fontSize: 20, fontWeight: 600, minWidth: 28, textAlign: 'center' }}>{quantity}</span>
              <button type="button" aria-label="เพิ่มจำนวน" disabled={quantity >= max} onClick={() => setQuantity((q) => clampQuantity(q + 1, day))} style={stepBtn(quantity >= max)}><Plus size={16} color="var(--ink)" /></button>
            </div>
          </div>
          <p style={{ fontSize: 12, color: 'var(--ink-soft)' }}>ราคาต่อหน่วยวันที่ {fmtDate(day.date)}: ฿{day.price.toLocaleString()} · ยอดชำระจริงคำนวณโดยเซิร์ฟเวอร์</p>
        </>
      )}
    </section>
  );
}
