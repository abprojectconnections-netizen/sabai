import { describe, expect, it, vi } from 'vitest';
import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import BootGate from '../../src/app/BootGate';
import { createMockRepository } from '../../src/repositories/mockRepository';

const cfg = Object.freeze({ appEnv: 'development', apiMode: 'mock', apiBaseUrl: '', version: '0', buildId: 't', isProduction: false });

describe('booking with a date and quantity (whole app, mock repository)', () => {
  it('loads availability once per visit and carries the chosen date and quantity to the summary', async () => {
    const repo = createMockRepository({ latencyMs: 0 });
    const spy = vi.spyOn(repo.catalog, 'availability');
    render(<BootGate configOverride={cfg} repositoryOverride={repo} />);
    await userEvent.type(await screen.findByPlaceholderText('you@email.com'), 'a@b.co');
    await userEvent.type(screen.getByPlaceholderText('••••••••'), 'password1');
    await userEvent.click(screen.getByRole('button', { name: 'เข้าสู่ระบบ' }));
    await userEvent.click(await screen.findByRole('button', { name: 'ค้นหา' }));
    await userEvent.click((await screen.findAllByText('ล้านนา วิว รีสอร์ท'))[0]);

    const picker = await screen.findByRole('region', { name: 'เลือกวันและจำนวน' });
    const open = await within(picker).findAllByRole('button', { name: /เหลือ 5/ });
    expect(within(picker).getAllByRole('button', { name: /เต็ม/ })[0]).toBeDisabled();
    await userEvent.click(open[1]);
    await userEvent.click(within(picker).getByRole('button', { name: 'เพิ่มจำนวน' }));
    expect(spy).toHaveBeenCalledTimes(1); // no reload loop while the customer picks
    expect(spy).toHaveBeenCalledWith('1');

    await userEvent.click(screen.getByRole('button', { name: 'จองเลย' }));
    expect(await screen.findByText(/· 2 หน่วย$/)).toBeInTheDocument();
    expect(screen.getByText('฿1,490 × 2')).toBeInTheDocument();
    expect(screen.getByText('฿2,980', { selector: 'span.font-display' })).toBeInTheDocument();

    // back to the item: the calendar is loaded again (fresh snapshot)
    await userEvent.click(screen.getByRole('button', { name: 'ย้อนกลับ' }));
    await screen.findByRole('region', { name: 'เลือกวันและจำนวน' });
    expect(spy).toHaveBeenCalledTimes(2);
  });
});
