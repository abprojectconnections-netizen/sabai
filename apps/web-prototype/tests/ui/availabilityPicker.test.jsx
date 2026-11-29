import { describe, expect, it, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { ListingDetailScreen } from '../../src/features/search/SearchScreens';
import { ApiError } from '../../src/repositories/errors';

const item = { id: 'i1', inventoryItemId: 'i1', type: 'hotel', name: 'ล้านนา วิว รีสอร์ท', location: 'เชียงใหม่', rating: 4.8, reviews: 10, price: 1490 };
const days = [
  { date: '2030-01-10', remaining: 0, available: false, price: 1490 },
  { date: '2030-01-11', remaining: 3, available: true, price: 1490 },
  { date: '2030-01-12', remaining: 5, available: true, price: 1590 },
];
const book = () => screen.getByRole('button', { name: 'จองเลย' });

describe('date and quantity picker', () => {
  it('preselects the first open day, disables full days, caps quantity and books the choice', async () => {
    const onBook = vi.fn();
    render(<ListingDetailScreen item={item} onBack={() => {}} onBook={onBook} loadAvailability={async () => days} />);
    expect(await screen.findByRole('button', { name: /11 .* เหลือ 3/ })).toHaveAttribute('aria-pressed', 'true');
    expect(screen.getByRole('button', { name: /10 .* เต็ม/ })).toBeDisabled();
    expect(screen.getByRole('button', { name: 'ลดจำนวน' })).toBeDisabled();
    const plus = screen.getByRole('button', { name: 'เพิ่มจำนวน' });
    await userEvent.click(plus);
    await userEvent.click(plus);
    expect(screen.getByTestId('quantity')).toHaveTextContent('3');
    expect(plus).toBeDisabled();

    await userEvent.click(screen.getByRole('button', { name: /12 .* เหลือ 5/ }));
    expect(screen.getByTestId('quantity')).toHaveTextContent('3'); // still allowed on that day
    await userEvent.click(book());
    expect(onBook).toHaveBeenCalledWith({ serviceDate: '2030-01-12', quantity: 3, unitPrice: 1590 });
  });
  it('lowers the quantity when the newly chosen day has fewer units', async () => {
    render(<ListingDetailScreen item={item} onBack={() => {}} onBook={() => {}} loadAvailability={async () => days} />);
    await userEvent.click(await screen.findByRole('button', { name: /12 .* เหลือ 5/ }));
    const plus = screen.getByRole('button', { name: 'เพิ่มจำนวน' });
    for (let i = 0; i < 4; i += 1) await userEvent.click(plus);
    expect(screen.getByTestId('quantity')).toHaveTextContent('5');
    await userEvent.click(screen.getByRole('button', { name: /11 .* เหลือ 3/ }));
    expect(screen.getByTestId('quantity')).toHaveTextContent('3');
  });
  it('cannot book while nothing is on sale, and offers a retry after a load error', async () => {
    const { unmount } = render(<ListingDetailScreen item={item} onBack={() => {}} onBook={() => {}} loadAvailability={async () => [days[0]]} />);
    expect(await screen.findByRole('button', { name: /10 .* เต็ม/ })).toBeDisabled();
    expect(book()).toBeDisabled();
    unmount();

    const load = vi.fn().mockRejectedValueOnce(new ApiError({ code: 'NETWORK_ERROR', message: 'x' })).mockResolvedValue(days);
    render(<ListingDetailScreen item={item} onBack={() => {}} onBook={() => {}} loadAvailability={load} />);
    expect(await screen.findByRole('alert')).toHaveTextContent('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้');
    expect(book()).toBeDisabled();
    await userEvent.click(screen.getByRole('button', { name: 'ลองอีกครั้ง' }));
    expect(await screen.findByRole('button', { name: /11 .* เหลือ 3/ })).toHaveAttribute('aria-pressed', 'true');
    expect(book()).toBeEnabled();
  });
  it('without a loader (local demo items) it books as before', async () => {
    const onBook = vi.fn();
    render(<ListingDetailScreen item={item} onBack={() => {}} onBook={onBook} />);
    await userEvent.click(book());
    expect(onBook).toHaveBeenCalledWith();
  });
});
