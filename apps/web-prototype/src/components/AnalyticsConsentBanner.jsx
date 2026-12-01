/** Asks once, before anything is collected. Both choices are equally easy; the answer can be changed in Settings. */
export function AnalyticsConsentBanner({ onAnswer }) {
  const btn = (primary) => ({
    flex: 1, padding: '10px 12px', borderRadius: 999, fontSize: 13, fontWeight: 700, cursor: 'pointer',
    border: primary ? 'none' : '1.5px solid var(--border)', background: primary ? 'var(--pine)' : 'var(--surface)', color: primary ? '#fff' : 'var(--ink)',
  });
  return (
    <div role="dialog" aria-label="ความยินยอมเก็บสถิติการใช้งาน"
      style={{ position: 'absolute', left: 12, right: 12, bottom: 84, zIndex: 50, padding: 16, borderRadius: 18, background: 'var(--surface)', border: '1px solid var(--border)', boxShadow: '0 8px 24px rgba(0,0,0,0.12)' }}>
      <p style={{ fontSize: 13.5, fontWeight: 700 }}>ช่วยเราปรับปรุงแอปได้ไหม?</p>
      <p style={{ fontSize: 12.5, color: 'var(--ink-soft)', marginTop: 6, lineHeight: 1.5 }}>
        เราขออนุญาตเก็บสถิติการใช้งานแบบไม่ระบุตัวตน (หน้าที่เปิดดู) ผ่าน Google Analytics for Firebase ซึ่งใช้คุกกี้
        ไม่มีการส่งชื่อ อีเมล หรือข้อมูลการชำระเงิน เปลี่ยนใจได้ทุกเมื่อที่ การตั้งค่า &gt; ความเป็นส่วนตัว
      </p>
      <div style={{ display: 'flex', gap: 10, marginTop: 12 }}>
        <button type="button" style={btn(false)} onClick={() => onAnswer(false)}>ไม่อนุญาต</button>
        <button type="button" style={btn(true)} onClick={() => onAnswer(true)}>อนุญาต</button>
      </div>
    </div>
  );
}
