import { describe, expect, it, vi } from 'vitest';
import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import BootGate from '../../src/app/BootGate';
import { createMockRepository } from '../../src/repositories/mockRepository';

const cfg = Object.freeze({ appEnv: 'development', apiMode: 'mock', apiBaseUrl: '', version: '0', buildId: 't', isProduction: false });

describe('real checkout with a QR provider (whole app)', () => {
  it('book -> pay -> QR screen -> server confirms -> confirmation with the server booking code', async () => {
    const repo = createMockRepository({ latencyMs: 0 });
    const snapshot = repo.loadAccountSnapshot.bind(repo);
    // listings that a real backend would return (with an inventory item id), and a provider that answers with a QR
    repo.loadAccountSnapshot = async () => {
      const s = await snapshot();
      return { ...s, listings: s.listings.map((l) => ({ ...l, inventoryItemId: `inv-${l.id}` })) };
    };
    const pay = vi.fn(async () => ({ bookingId: 'bk-1', bookingCode: '', status: 'PENDING_PAYMENT', payableTotal: 1490, qrPayload: '000201QRDATA', expiresAt: new Date(Date.now() + 900000).toISOString() }));
    const status = vi.fn().mockResolvedValueOnce({ status: 'PENDING_PAYMENT', paymentStatus: 'PENDING', bookingCode: 'SB1234', payableTotal: 1490 })
      .mockResolvedValue({ status: 'PAID', paymentStatus: 'CAPTURED', bookingCode: 'SB1234', payableTotal: 1490 });
    repo.checkout = { supported: true, pay, status };
    const availability = repo.catalog.availability;
    repo.catalog = { availability: (id, w) => availability(String(id).replace('inv-', ''), w) };

    render(<BootGate configOverride={cfg} repositoryOverride={repo} />);
    await userEvent.type(await screen.findByPlaceholderText('you@email.com'), 'a@b.co');
    await userEvent.type(screen.getByPlaceholderText('••••••••'), 'password1');
    await userEvent.click(screen.getByRole('button', { name: 'เข้าสู่ระบบ' }));
    await userEvent.click(await screen.findByRole('button', { name: 'ค้นหา' }));
    await userEvent.click((await screen.findAllByText('ล้านนา วิว รีสอร์ท'))[0]);
    const picker = await screen.findByRole('region', { name: 'เลือกวันและจำนวน' });
    await within(picker).findAllByRole('button', { name: /เหลือ 5/ });
    await userEvent.click(screen.getByRole('button', { name: 'จองเลย' }));
    await userEvent.click(await screen.findByRole('button', { name: 'ดำเนินการชำระเงิน' }));
    await userEvent.click(await screen.findByRole('button', { name: 'ยืนยันการชำระเงิน' }));

    expect(await screen.findByRole('img', { name: /QR พร้อมเพย์ ยอด ฿1,490/ })).toBeInTheDocument();
    expect(pay).toHaveBeenCalledWith(expect.objectContaining({ inventoryItemId: 'inv-1', quantity: 1, method: 'PROMPTPAY_QR' }));
    await userEvent.click(screen.getByRole('button', { name: 'ตรวจสอบสถานะตอนนี้' })); // still pending
    expect(screen.getByText('กำลังรอการยืนยันการชำระเงินจากธนาคาร...')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'ตรวจสอบสถานะตอนนี้' })); // now paid
    expect(await screen.findByText(/SB1234/)).toBeInTheDocument();
    expect(screen.queryByRole('img', { name: /QR พร้อมเพย์/ })).toBeNull();
    expect(status).toHaveBeenCalledWith('bk-1');
  });
});
