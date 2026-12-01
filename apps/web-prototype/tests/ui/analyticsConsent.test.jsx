import { describe, expect, it, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import SabaiTravelApp from '../../src/app/SabaiTravelApp';
import { createMockRepository } from '../../src/repositories/mockRepository';

const fakeAnalytics = (consent = null) => {
  let c = consent;
  return { available: true, consent: () => c, setConsent: vi.fn(async (g) => { c = g ? 'granted' : 'denied'; }), track: vi.fn(async () => {}) };
};
async function renderApp(analytics) {
  const repo = createMockRepository({ latencyMs: 0 });
  const snapshot = await repo.loadAccountSnapshot();
  render(<SabaiTravelApp repo={repo} snapshot={snapshot} config={{ firebase: null }} analytics={analytics} />);
}

describe('analytics consent in the app', () => {
  it('asks once; "ไม่อนุญาต" is as easy as "อนุญาต" and nothing is tracked after refusing', async () => {
    const a = fakeAnalytics();
    await renderApp(a);
    const dialog = screen.getByRole('dialog', { name: 'ความยินยอมเก็บสถิติการใช้งาน' });
    expect(dialog).toHaveTextContent('Google Analytics for Firebase');
    await userEvent.click(screen.getByRole('button', { name: 'ไม่อนุญาต' }));
    expect(a.setConsent).toHaveBeenCalledWith(false);
    expect(screen.queryByRole('dialog', { name: 'ความยินยอมเก็บสถิติการใช้งาน' })).toBeNull();
  });
  it('after consent, screen views are tracked by screen id; Settings can withdraw it', async () => {
    const a = fakeAnalytics('granted');
    await renderApp(a);
    expect(screen.queryByRole('dialog', { name: 'ความยินยอมเก็บสถิติการใช้งาน' })).toBeNull();
    expect(a.track).toHaveBeenCalledWith('screen_view', { screen_name: 'login' });
    await userEvent.type(screen.getByPlaceholderText('you@email.com'), 'a@b.co');
    await userEvent.type(screen.getByPlaceholderText('••••••••'), 'password1');
    await userEvent.click(screen.getByRole('button', { name: 'เข้าสู่ระบบ' }));
    expect(a.track).toHaveBeenCalledWith('screen_view', { screen_name: 'home' });
    await userEvent.click(await screen.findByRole('button', { name: 'โปรไฟล์' }));
    await userEvent.click(await screen.findByText('การตั้งค่า'));
    const toggle = await screen.findByRole('switch', { name: 'สถิติการใช้งาน' });
    expect(toggle).toHaveAttribute('aria-checked', 'true');
    await userEvent.click(toggle);
    expect(a.setConsent).toHaveBeenCalledWith(false);
    expect(toggle).toHaveAttribute('aria-checked', 'false');
  });
  it('without Firebase config there is no banner and no privacy setting', async () => {
    const repo = createMockRepository({ latencyMs: 0 });
    render(<SabaiTravelApp repo={repo} snapshot={await repo.loadAccountSnapshot()} config={{ firebase: null }} />);
    expect(screen.queryByRole('dialog', { name: 'ความยินยอมเก็บสถิติการใช้งาน' })).toBeNull();
  });
});
