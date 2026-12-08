import { describe, expect, it } from 'vitest';
import { render, screen } from '@testing-library/react';
import { PaymentScreen } from '../../src/features/booking/CheckoutScreens';
import { ProfileScreen } from '../../src/features/profile/ProfileScreen';
import { WALLET_ENABLED } from '../../src/config/features';

// Owner decision 2026-12-07: the wallet is closed; refunds go back to the original payment method only.
describe('wallet is closed', () => {
  const noop = () => {};

  it('is switched off', () => {
    expect(WALLET_ENABLED).toBe(false);
  });

  it('is not offered as a payment method', () => {
    render(<PaymentScreen total={1000} method="promptpay" setMethod={noop} onBack={noop} onConfirm={noop} processing={false} walletBalance={4250} error="" />);
    expect(screen.getByText('พร้อมเพย์ (PromptPay)')).toBeInTheDocument();
    expect(screen.getByText('บัตรเครดิต/เดบิต')).toBeInTheDocument();
    expect(screen.queryByText('Sabai Wallet')).toBeNull();
  });

  it('has no wallet entry in the profile menu', () => {
    render(<ProfileScreen onLogout={noop} onWalletTap={noop} onReviewsTap={noop} onCouponTap={noop} onHelpTap={noop} onBookingsTap={noop} onSettingsTap={noop} onCommunityTap={noop} />);
    expect(screen.getByText('การจองของฉัน')).toBeInTheDocument();
    expect(screen.queryByText('กระเป๋าเงิน')).toBeNull();
  });
});
