import { describe, expect, it, vi } from 'vitest';
import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { PromptPayScreen } from '../../src/features/booking/PromptPayScreen';
import { ApiError } from '../../src/repositories/errors';

const NOW = Date.parse('2030-01-10T10:00:00Z');
const pending = { bookingId: 'bk1', qrPayload: '00020101021229370016A000000677010111', payableTotal: 2980, expiresAt: '2030-01-10T10:15:00Z' };
const server = (...answers) => {
  const fn = vi.fn();
  answers.forEach((a) => (a instanceof Error ? fn.mockRejectedValueOnce(a) : fn.mockResolvedValueOnce(a)));
  return fn.mockResolvedValue(answers.at(-1) instanceof Error ? { status: 'PENDING_PAYMENT' } : answers.at(-1));
};

describe('PromptPay waiting screen', () => {
  it('shows the QR, the server amount and the countdown, then moves on only when the server says paid', async () => {
    const check = server({ status: 'PENDING_PAYMENT', paymentStatus: 'PENDING' }, { status: 'PAID', bookingCode: 'SB777' });
    const onPaid = vi.fn();
    render(<PromptPayScreen pending={pending} check={check} onPaid={onPaid} onBack={() => {}} pollMs={20} now={() => NOW} />);
    const img = await screen.findByRole('img', { name: 'QR พร้อมเพย์ ยอด ฿2,980' });
    expect(img.getAttribute('src')).toMatch(/^data:image\/svg\+xml;utf8,/);
    expect(screen.getByTestId('qr-amount')).toHaveTextContent('฿2,980');
    expect(screen.getByTestId('qr-countdown')).toHaveTextContent('ชำระภายใน 15:00 นาที');
    await waitFor(() => expect(onPaid).toHaveBeenCalledWith('SB777'));
    await new Promise((r) => setTimeout(r, 80));
    expect(onPaid).toHaveBeenCalledTimes(1); // polling stops once paid
    expect(check).toHaveBeenCalledWith('bk1');
  });
  it('a failed payment stops waiting and never calls onPaid', async () => {
    const onPaid = vi.fn();
    render(<PromptPayScreen pending={pending} check={server({ status: 'PENDING_PAYMENT', paymentStatus: 'FAILED' })} onPaid={onPaid} onBack={() => {}} pollMs={20} now={() => NOW} />);
    expect(await screen.findByRole('alert')).toHaveTextContent('การชำระเงินไม่สำเร็จ');
    expect(screen.getByRole('button', { name: 'กลับ' })).toBeInTheDocument();
    expect(onPaid).not.toHaveBeenCalled();
  });
  it('a network error keeps waiting (it is not a failed payment), and "check now" asks the server', async () => {
    const check = server(new ApiError({ code: 'NETWORK_ERROR', message: 'x' }));
    render(<PromptPayScreen pending={pending} check={check} onPaid={() => {}} onBack={() => {}} pollMs={100000} now={() => NOW} />);
    await userEvent.click(screen.getByRole('button', { name: 'ตรวจสอบสถานะตอนนี้' }));
    expect(await screen.findByText(/ตรวจสอบสถานะไม่สำเร็จ/)).toBeInTheDocument();
    expect(screen.getByRole('status', { name: '' })).toBeDefined();
    expect(screen.getByText('กำลังรอการยืนยันการชำระเงินจากธนาคาร...')).toBeInTheDocument();
    expect(check).toHaveBeenCalledTimes(1);
  });
  it('when the time is up it asks the server, which expires the booking', async () => {
    const check = server({ status: 'CANCELLED' });
    render(<PromptPayScreen pending={{ ...pending, expiresAt: '2030-01-10T09:59:00Z' }} check={check} onPaid={() => {}} onBack={() => {}} pollMs={100000} now={() => NOW} />);
    expect(await screen.findByRole('alert')).toHaveTextContent('หมดเวลาชำระเงินแล้ว');
    expect(check).toHaveBeenCalledTimes(1);
    expect(screen.queryByTestId('qr-countdown')).toBeNull();
  });
});
