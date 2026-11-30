import { useCallback, useEffect, useRef, useState } from 'react';
import QRCode from 'qrcode';
import { PrimaryButton, TopBar } from '../../components/ui';
import { fmtCountdown, paymentOutcome, secondsLeft } from '../../domain/paymentWait';
import { describeApiErrorTh } from '../../repositories/errors';

const systemNow = () => Date.now();

const MESSAGES = {
  failed: 'การชำระเงินไม่สำเร็จ กรุณาลองจองใหม่อีกครั้ง',
  expired: 'หมดเวลาชำระเงินแล้ว การจองถูกยกเลิกและที่ว่างถูกคืนแล้ว กรุณาจองใหม่อีกครั้ง',
};

/**
 * Shows the PromptPay QR returned by the server and waits for the SERVER to report the booking as paid (polling `check`).
 * Scanning, the countdown and the "check now" button never mark anything as paid on their own.
 * `pending`: { bookingId, qrPayload, payableTotal, expiresAt }. `onPaid(bookingCode)` is called once.
 */
export function PromptPayScreen({ pending, check, onPaid, onBack, pollMs = 4000, now = systemNow }) {
  const [svg, setSvg] = useState('');
  const [qrError, setQrError] = useState(false);
  const [outcome, setOutcome] = useState('waiting');
  const [checkError, setCheckError] = useState('');
  const [nowMs, setNowMs] = useState(now());
  const done = useRef(false);

  useEffect(() => {
    let live = true;
    QRCode.toString(pending.qrPayload, { type: 'svg', margin: 1, errorCorrectionLevel: 'M' })
      .then((s) => { if (live) setSvg(s); })
      .catch(() => { if (live) setQrError(true); });
    return () => { live = false; };
  }, [pending.qrPayload]);

  const poll = useCallback(async () => {
    if (done.current) return;
    try {
      const r = await check(pending.bookingId);
      setCheckError('');
      const o = paymentOutcome(r.status, r.paymentStatus);
      if (done.current) return;
      if (o === 'paid') { done.current = true; setOutcome('paid'); onPaid(r.bookingCode); return; }
      if (o !== 'waiting') { done.current = true; setOutcome(o); }
    } catch (e) {
      setCheckError(describeApiErrorTh(e)); // keep waiting: a network blip is not a failed payment
    }
  }, [check, onPaid, pending.bookingId]);

  useEffect(() => {
    const id = setInterval(poll, pollMs);
    return () => clearInterval(id);
  }, [poll, pollMs]);

  useEffect(() => {
    const id = setInterval(() => setNowMs(now()), 1000);
    return () => clearInterval(id);
  }, [now]);

  const left = secondsLeft(pending.expiresAt, nowMs);
  // When the timer runs out, ask the server once more: it is the one that expires the booking.
  useEffect(() => { if (left === 0) poll(); }, [left, poll]);

  const waiting = outcome === 'waiting';
  return (
    <div style={{ display: 'flex', flexDirection: 'column', minHeight: '100%' }}>
      <TopBar title="ชำระเงินด้วยพร้อมเพย์" onBack={onBack} />
      <div style={{ padding: '8px 22px 22px', display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 14, textAlign: 'center' }}>
        <p style={{ fontSize: 13, color: 'var(--ink-soft)' }}>สแกน QR นี้ด้วยแอปธนาคารของคุณ</p>
        <div style={{ width: 232, height: 232, borderRadius: 18, background: '#fff', border: '1.5px solid var(--border)', display: 'flex', alignItems: 'center', justifyContent: 'center', opacity: waiting ? 1 : 0.35 }}>
          {svg && <img src={`data:image/svg+xml;utf8,${encodeURIComponent(svg)}`} alt={`QR พร้อมเพย์ ยอด ฿${pending.payableTotal.toLocaleString()}`} width={208} height={208} />}
          {!svg && !qrError && <span role="status" style={{ fontSize: 12.5, color: 'var(--ink-soft)' }}>กำลังสร้าง QR...</span>}
          {qrError && <span role="alert" style={{ fontSize: 12.5, color: 'var(--danger)' }}>แสดง QR ไม่ได้ กรุณาลองใหม่</span>}
        </div>
        <p className="font-display" style={{ fontSize: 26, fontWeight: 600 }} data-testid="qr-amount">฿{pending.payableTotal.toLocaleString()}</p>
        {waiting && left !== null && <p data-testid="qr-countdown" style={{ fontSize: 13, color: 'var(--ink-soft)' }}>ชำระภายใน {fmtCountdown(left)} นาที</p>}
        {waiting && <p role="status" style={{ fontSize: 13, fontWeight: 600, color: 'var(--pine)' }}>กำลังรอการยืนยันการชำระเงินจากธนาคาร...</p>}
        {!waiting && outcome !== 'paid' && <p role="alert" style={{ fontSize: 13, fontWeight: 600, color: 'var(--danger)' }}>{MESSAGES[outcome]}</p>}
        {checkError && waiting && <p style={{ fontSize: 12, color: 'var(--ink-soft)' }}>ตรวจสอบสถานะไม่สำเร็จ ({checkError}) ระบบจะลองใหม่อัตโนมัติ</p>}
        <p style={{ fontSize: 11.5, color: 'var(--ink-soft)' }}>ยอดเงินคำนวณโดยเซิร์ฟเวอร์ การจองจะยืนยันเมื่อได้รับการยืนยันจากผู้ให้บริการชำระเงินเท่านั้น</p>
      </div>
      <div style={{ marginTop: 'auto', padding: '0 22px 24px' }}>
        {waiting ? <PrimaryButton onClick={poll}>ตรวจสอบสถานะตอนนี้</PrimaryButton> : <PrimaryButton onClick={onBack}>กลับ</PrimaryButton>}
      </div>
    </div>
  );
}
