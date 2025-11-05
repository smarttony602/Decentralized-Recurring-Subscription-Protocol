import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

const accounts = simnet.getAccounts();
const deployer = accounts.get('deployer')!;
const merchant = accounts.get('wallet_1')!;
const subscriber = accounts.get('wallet_2')!;

describe('Decentralized Subscription Protocol', () => {
  beforeEach(() => {
    simnet.setEpoch('3.0');
  });

  describe('Plan Creation', () => {
    it('allows merchant to create a subscription plan', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [
          Cl.stringAscii('Premium Plan'),
          Cl.uint(1000000), // 1 STX
          Cl.uint(144), // 1 day in blocks
        ],
        merchant
      );

      expect(result).toBeOk(Cl.uint(1));
    });

    it('rejects plan with zero amount', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [
          Cl.stringAscii('Free Plan'),
          Cl.uint(0),
          Cl.uint(144),
        ],
        merchant
      );

      expect(result).toBeErr(Cl.uint(103)); // err-invalid-amount
    });

    it('rejects plan with interval less than minimum', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [
          Cl.stringAscii('Short Plan'),
          Cl.uint(1000000),
          Cl.uint(100), // Less than min-interval (144)
        ],
        merchant
      );

      expect(result).toBeErr(Cl.uint(104)); // err-invalid-interval
    });
  });

  describe('Subscription Management', () => {
    beforeEach(() => {
      // Create a plan first
      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [
          Cl.stringAscii('Test Plan'),
          Cl.uint(1000000),
          Cl.uint(144),
        ],
        merchant
      );
    });

    it('allows user to subscribe to a plan', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'subscribe',
        [Cl.uint(1)],
        subscriber
      );

      expect(result).toBeOk(Cl.bool(true));
    });

    it('prevents duplicate subscriptions', () => {
      // First subscription
      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'subscribe',
        [Cl.uint(1)],
        subscriber
      );

      // Try to subscribe again
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'subscribe',
        [Cl.uint(1)],
        subscriber
      );

      expect(result).toBeErr(Cl.uint(108)); // err-already-exists
    });

    it('allows user to unsubscribe', () => {
      // Subscribe first
      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'subscribe',
        [Cl.uint(1)],
        subscriber
      );

      // Unsubscribe
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'unsubscribe',
        [Cl.uint(1)],
        subscriber
      );

      expect(result).toBeOk(Cl.bool(true));
    });
  });

  describe('Payment Processing', () => {
    beforeEach(() => {
      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [
          Cl.stringAscii('Monthly Plan'),
          Cl.uint(1000000),
          Cl.uint(144),
        ],
        merchant
      );

      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'subscribe',
        [Cl.uint(1)],
        subscriber
      );
    });

    it('prevents processing payment before due date', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'process-payment',
        [Cl.principal(subscriber), Cl.uint(1)],
        deployer
      );

      expect(result).toBeErr(Cl.uint(106)); // err-payment-not-due
    });

    it('allows processing payment after interval', () => {
      // Advance blocks to make payment due
      simnet.mineEmptyBlocks(150);

      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'process-payment',
        [Cl.principal(subscriber), Cl.uint(1)],
        deployer
      );

      expect(result).toBeOk(Cl.bool(true));
    });
  });

  describe('Merchant Balance Withdrawal', () => {
    it('allows merchant to withdraw balance', () => {
      // Create plan and get a subscriber
      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [
          Cl.stringAscii('Test Plan'),
          Cl.uint(1000000),
          Cl.uint(144),
        ],
        merchant
      );

      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'subscribe',
        [Cl.uint(1)],
        subscriber
      );

      // Withdraw
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'withdraw-merchant-balance',
        [],
        merchant
      );

      expect(result).toBeOk(Cl.uint(975000)); // Amount minus 2.5% fee
    });

    it('prevents withdrawal with zero balance', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'withdraw-merchant-balance',
        [],
        merchant
      );

      expect(result).toBeErr(Cl.uint(107)); // err-insufficient-balance
    });
  });

  describe('Read-Only Functions', () => {
    it('returns subscription plan details', () => {
      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [
          Cl.stringAscii('Premium'),
          Cl.uint(2000000),
          Cl.uint(288),
        ],
        merchant
      );

      const { result } = simnet.callReadOnlyFn(
        'DecentRecurring_SubProtocol',
        'get-subscription-plan',
        [Cl.uint(1)],
        deployer
      );

      expect(result).toBeSome();
    });

    it('calculates platform fee correctly', () => {
      const { result } = simnet.callReadOnlyFn(
        'DecentRecurring_SubProtocol',
        'calculate-platform-fee',
        [Cl.uint(1000000)],
        deployer
      );

      expect(result).toBe(Cl.uint(25000)); // 2.5% of 1000000
    });

    it('checks if payment is due', () => {
      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'create-plan',
        [Cl.stringAscii('Test'), Cl.uint(1000000), Cl.uint(144)],
        merchant
      );

      simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'subscribe',
        [Cl.uint(1)],
        subscriber
      );

      const { result } = simnet.callReadOnlyFn(
        'DecentRecurring_SubProtocol',
        'is-payment-due',
        [Cl.principal(subscriber), Cl.uint(1)],
        deployer
      );

      expect(result).toBe(Cl.bool(false));
    });
  });

  describe('Admin Functions', () => {
    it('allows owner to set platform fee', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'set-platform-fee',
        [Cl.uint(500)], // 5%
        deployer
      );

      expect(result).toBeOk(Cl.bool(true));
    });

    it('prevents non-owner from setting platform fee', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'set-platform-fee',
        [Cl.uint(500)],
        merchant
      );

      expect(result).toBeErr(Cl.uint(100)); // err-owner-only
    });

    it('allows owner to set treasury address', () => {
      const { result } = simnet.callPublicFn(
        'DecentRecurring_SubProtocol',
        'set-treasury',
        [Cl.principal(merchant)],
        deployer
      );

      expect(result).toBeOk(Cl.bool(true));
    });
  });
});