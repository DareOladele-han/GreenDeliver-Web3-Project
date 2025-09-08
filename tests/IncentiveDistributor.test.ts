// IncentiveDistributor.test.ts
import { describe, expect, it, beforeEach } from "vitest";

// Mock traits/interfaces
interface Delivery {
  sender: string;
  mode: string;
  carbonScore: number;
  status: string;
}

interface DeliveryRegistryMock {
  getDelivery(id: number): { ok: boolean; value: Delivery | number };
}

interface Sip010Mock {
  transfer(amount: number, sender: string, recipient: string, memo: null): { ok: boolean; value: boolean | number };
}

// Interfaces for type safety
interface ClarityResponse<T> {
  ok: boolean;
  value: T | number; // number for error codes
}

interface RewardRecord {
  deliveryId: number;
  amount: number;
  claimant: string;
  vestedAt: number;
  claimed: boolean;
}

interface ContractState {
  paused: boolean;
  admin: string;
  baseReward: number;
  scoreMultiplier: number;
  vestingPeriod: number;
  rewards: Map<number, RewardRecord>;
  repeatBonuses: Map<string, number>;
  slashedRewards: Map<number, number>;
  rewardCounter: number;
  currentBlock: number; // Mock block height
}

// Mock contract implementation
class IncentiveDistributorMock {
  private state: ContractState = {
    paused: false,
    admin: "contract-owner",
    baseReward: 100,
    scoreMultiplier: 2,
    vestingPeriod: 144,
    rewards: new Map(),
    repeatBonuses: new Map(),
    slashedRewards: new Map(),
    rewardCounter: 0,
    currentBlock: 1000,
  };

  private MAX_CARBON_SCORE = 100;
  private MIN_REWARD = 10;
  private ERR_NOT_AUTHORIZED = 300;
  private ERR_NOT_VERIFIED = 301;
  private ERR_INVALID_SCORE = 302;
  private ERR_PAUSED = 303;
  private ERR_VESTING_NOT_READY = 304;
  private ERR_NO_REWARD = 305;
  private ERR_ALREADY_CLAIMED = 306;

  // Mock block-height
  private getBlockHeight() {
    return this.state.currentBlock;
  }

  // Allow advancing block for testing
  advanceBlock(blocks: number) {
    this.state.currentBlock += blocks;
  }

  setAdmin(caller: string, newAdmin: string): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    this.state.admin = newAdmin;
    return { ok: true, value: true };
  }

  pauseContract(caller: string): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    this.state.paused = true;
    return { ok: true, value: true };
  }

  unpauseContract(caller: string): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    this.state.paused = false;
    return { ok: true, value: true };
  }

  setBaseReward(caller: string, newBase: number): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    this.state.baseReward = newBase;
    return { ok: true, value: true };
  }

  setScoreMultiplier(caller: string, newMultiplier: number): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    this.state.scoreMultiplier = newMultiplier;
    return { ok: true, value: true };
  }

  setVestingPeriod(caller: string, newPeriod: number): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    this.state.vestingPeriod = newPeriod;
    return { ok: true, value: true };
  }

  calculateReward(deliveryId: number, registry: DeliveryRegistryMock): ClarityResponse<number> {
    if (this.state.paused) {
      return { ok: false, value: this.ERR_PAUSED };
    }
    const deliveryResp = registry.getDelivery(deliveryId);
    if (!deliveryResp.ok) {
      return { ok: false, value: this.ERR_NOT_VERIFIED };
    }
    const delivery = deliveryResp.value as Delivery;
    if (delivery.status !== "verified") {
      return { ok: false, value: this.ERR_NOT_VERIFIED };
    }
    const score = delivery.carbonScore;
    if (score > this.MAX_CARBON_SCORE) {
      return { ok: false, value: this.ERR_INVALID_SCORE };
    }
    const sender = delivery.sender;
    const repeatCount = this.state.repeatBonuses.get(sender) ?? 0;
    const base = this.state.baseReward;
    const multiplier = this.state.scoreMultiplier;
    const bonus = repeatCount * 5;
    const rawReward = base * (multiplier + (this.MAX_CARBON_SCORE - score));
    const finalReward = Math.floor((rawReward * (100 + bonus)) / 100);
    if (finalReward < this.MIN_REWARD) {
      return { ok: false, value: this.ERR_NO_REWARD };
    }
    return { ok: true, value: finalReward };
  }

  distributeReward(deliveryId: number, token: Sip010Mock, registry: DeliveryRegistryMock): ClarityResponse<number> {
    const calcResp = this.calculateReward(deliveryId, registry);
    if (!calcResp.ok) {
      return calcResp as ClarityResponse<number>;
    }
    const rewardAmount = calcResp.value as number;
    const deliveryResp = registry.getDelivery(deliveryId);
    const delivery = deliveryResp.value as Delivery;
    const claimant = delivery.sender;
    const id = this.state.rewardCounter + 1;
    if (this.state.rewards.has(id)) {
      return { ok: false, value: this.ERR_ALREADY_CLAIMED };
    }
    // Simulate token mint/transfer
    const tokenResp = token.transfer(rewardAmount, "contract", claimant, null);
    if (!tokenResp.ok) {
      return { ok: false, value: tokenResp.value as number };
    }
    this.state.rewards.set(id, {
      deliveryId,
      amount: rewardAmount,
      claimant,
      vestedAt: this.getBlockHeight() + this.state.vestingPeriod,
      claimed: false,
    });
    const currentRepeat = this.state.repeatBonuses.get(claimant) ?? 0;
    this.state.repeatBonuses.set(claimant, currentRepeat + 1);
    this.state.rewardCounter = id;
    return { ok: true, value: id };
  }

  claimVestedReward(rewardId: number, token: Sip010Mock, caller: string): ClarityResponse<number> {
    if (this.state.paused) {
      return { ok: false, value: this.ERR_PAUSED };
    }
    const reward = this.state.rewards.get(rewardId);
    if (!reward) {
      return { ok: false, value: this.ERR_NOT_VERIFIED };
    }
    if (caller !== reward.claimant) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    if (reward.claimed) {
      return { ok: false, value: this.ERR_ALREADY_CLAIMED };
    }
    if (this.getBlockHeight() < reward.vestedAt) {
      return { ok: false, value: this.ERR_VESTING_NOT_READY };
    }
    const slashed = this.state.slashedRewards.get(reward.deliveryId) ?? 0;
    const netAmount = reward.amount - slashed;
    if (netAmount <= 0) {
      return { ok: false, value: this.ERR_NO_REWARD };
    }
    // Simulate claim transfer
    const tokenResp = token.transfer(netAmount, "contract", caller, null);
    if (!tokenResp.ok) {
      return { ok: false, value: tokenResp.value as number };
    }
    this.state.rewards.set(rewardId, { ...reward, claimed: true });
    return { ok: true, value: netAmount };
  }

  slashReward(caller: string, rewardId: number, slashAmount: number): ClarityResponse<boolean> {
    if (caller !== this.state.admin) {
      return { ok: false, value: this.ERR_NOT_AUTHORIZED };
    }
    const reward = this.state.rewards.get(rewardId);
    if (!reward) {
      return { ok: false, value: this.ERR_NOT_VERIFIED };
    }
    if (slashAmount > reward.amount) {
      return { ok: false, value: 102 }; // Reuse invalid amount
    }
    this.state.slashedRewards.set(reward.deliveryId, slashAmount);
    return { ok: true, value: true };
  }

  getRewardDetails(id: number): ClarityResponse<RewardRecord | null> {
    return { ok: true, value: this.state.rewards.get(id) ?? null };
  }

  getRepeatBonus(account: string): ClarityResponse<number> {
    return { ok: true, value: this.state.repeatBonuses.get(account) ?? 0 };
  }

  isPaused(): ClarityResponse<boolean> {
    return { ok: true, value: this.state.paused };
  }
}

// Test setup
const accounts = {
  owner: "contract-owner",
  user1: "wallet_1",
  user2: "wallet_2",
};

describe("IncentiveDistributor Contract", () => {
  let contract: IncentiveDistributorMock;
  let mockRegistry: DeliveryRegistryMock;
  let mockToken: Sip010Mock;

  beforeEach(() => {
    contract = new IncentiveDistributorMock();
    mockRegistry = {
      getDelivery: (id: number) => {
        if (id === 1) {
          return { ok: true, value: { sender: accounts.user1, mode: "bike", carbonScore: 20, status: "verified" } };
        }
        if (id === 2) {
          return { ok: true, value: { sender: accounts.user1, mode: "electric", carbonScore: 30, status: "verified" } };
        }
        return { ok: false, value: 301 };
      },
    };
    mockToken = {
      transfer: (amount: number, sender: string, recipient: string, memo: null) => {
        return { ok: true, value: true };
      },
    };
  });

  it("should allow admin to set parameters", () => {
    const setBase = contract.setBaseReward(accounts.owner, 200);
    expect(setBase).toEqual({ ok: true, value: true });

    const setMultiplier = contract.setScoreMultiplier(accounts.owner, 3);
    expect(setMultiplier).toEqual({ ok: true, value: true });

    const setVesting = contract.setVestingPeriod(accounts.owner, 288);
    expect(setVesting).toEqual({ ok: true, value: true });
  });

  it("should prevent non-admin from setting parameters", () => {
    const setBase = contract.setBaseReward(accounts.user1, 200);
    expect(setBase).toEqual({ ok: false, value: 300 });
  });

  it("should calculate reward correctly with bonus", () => {
    // Set base-reward to 200 to match expected 16400
    contract.setBaseReward(accounts.owner, 200);

    const calc1 = contract.calculateReward(1, mockRegistry);
    expect(calc1).toEqual({ ok: true, value: 200 * (2 + (100 - 20)) }); // 16400

    // Simulate prior delivery for bonus
    contract.distributeReward(1, mockToken, mockRegistry);

    const calc2 = contract.calculateReward(2, mockRegistry);
    const raw = 200 * (2 + (100 - 30));
    const withBonus = Math.floor((raw * 105) / 100); // 5% bonus
    expect(calc2).toEqual({ ok: true, value: withBonus }); // 14700
  });

  it("should distribute reward and update repeat bonus", () => {
    contract.setBaseReward(accounts.owner, 200);
    const dist = contract.distributeReward(1, mockToken, mockRegistry);
    expect(dist).toEqual({ ok: true, value: 1 });

    const details = contract.getRewardDetails(1);
    expect(details).toEqual({
      ok: true,
      value: expect.objectContaining({
        amount: 200 * (2 + (100 - 20)),
        claimant: accounts.user1,
        claimed: false,
      }),
    });

    const bonus = contract.getRepeatBonus(accounts.user1);
    expect(bonus).toEqual({ ok: true, value: 1 });
  });

  it("should allow claiming after vesting", () => {
    contract.setBaseReward(accounts.owner, 200);
    contract.distributeReward(1, mockToken, mockRegistry);

    // Try claim too early
    const earlyClaim = contract.claimVestedReward(1, mockToken, accounts.user1);
    expect(earlyClaim).toEqual({ ok: false, value: 304 });

    // Advance block
    contract.advanceBlock(200);

    const claim = contract.claimVestedReward(1, mockToken, accounts.user1);
    expect(claim).toEqual({ ok: true, value: 200 * (2 + (100 - 20)) });
  });

  it("should apply slash to claim", () => {
    contract.setBaseReward(accounts.owner, 200);
    contract.distributeReward(1, mockToken, mockRegistry);
    const slash = contract.slashReward(accounts.owner, 1, 1000);
    expect(slash).toEqual({ ok: true, value: true });

    contract.advanceBlock(200);

    const claim = contract.claimVestedReward(1, mockToken, accounts.user1);
    const expected = (200 * (2 + (100 - 20))) - 1000;
    expect(claim).toEqual({ ok: true, value: expected });
  });

  it("should pause and prevent distributions", () => {
    contract.pauseContract(accounts.owner);

    const dist = contract.distributeReward(1, mockToken, mockRegistry);
    expect(dist).toEqual({ ok: false, value: 303 });
  });
});