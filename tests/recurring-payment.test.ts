import { Cl } from "@stacks/transactions";
import { describe, it, expect } from "vitest";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const merchant = accounts.get("wallet_1")!;

// Helper to read the current deposit balance via read-only function
function getDeposit(address: string) {
  const res = simnet.callReadOnlyFn(
    "recurring-payment",
    "get-deposit",
    [Cl.standardPrincipal(address)],
    deployer
  );
  return res.result;
}

describe("recurring-payment contract", () => {
  it("allows a user to deposit funds and tracks balance", () => {
    const amount = 100_000_000n; // 100 STX in micro-STX for example

    const response = simnet.callPublicFn(
      "recurring-payment",
      "deposit-funds",
      [Cl.uint(amount)],
      deployer
    );

    expect(response.result).toBeOk(Cl.bool(true));

    const balance = getDeposit(deployer);
    expect(balance).toBeOk(Cl.uint(amount));
  });

  it("processes a subscription payment from the deposit to the merchant", () => {
    const amount = 50_000_000n; // 50 STX

    // Fund the vault
    simnet.callPublicFn(
      "recurring-payment",
      "deposit-funds",
      [Cl.uint(amount)],
      deployer
    );

    // Create a monthly subscription for the merchant
    const createResponse = simnet.callPublicFn(
      "recurring-payment",
      "create-subscription",
      [
        Cl.uint(amount),
        Cl.uint(1), // period-monthly
        Cl.standardPrincipal(merchant),
      ],
      deployer
    );
    expect(createResponse.result).toBeOk(Cl.bool(true));

    // Process the subscription from any keeper (use merchant for simplicity)
    const processResponse = simnet.callPublicFn(
      "recurring-payment",
      "process-subscription",
      [Cl.standardPrincipal(deployer)],
      merchant
    );

    expect(processResponse.result).toBeOk(Cl.bool(true));

    // After charging once, the remaining deposit should be zero
    const balance = getDeposit(deployer);
    expect(balance).toBeOk(Cl.uint(0n));
  });

  it("prevents processing when there is not enough deposit", () => {
    const smallAmount = 10_000_000n;

    // Fresh simulation for clarity
    const localAccounts = simnet.getAccounts();
    const user = localAccounts.get("wallet_2")!;

    // User deposits a small amount
    simnet.callPublicFn(
      "recurring-payment",
      "deposit-funds",
      [Cl.uint(smallAmount)],
      user
    );

    // But creates a subscription that charges double that
    simnet.callPublicFn(
      "recurring-payment",
      "create-subscription",
      [
        Cl.uint(smallAmount * 2n),
        Cl.uint(1),
        Cl.standardPrincipal(merchant),
      ],
      user
    );

    const processResponse = simnet.callPublicFn(
      "recurring-payment",
      "process-subscription",
      [Cl.standardPrincipal(user)],
      merchant
    );

    // err-insufficient-deposit = u102
    expect(processResponse.result).toBeErr(Cl.uint(102));
  });

  it("allows a user to cancel an active subscription", () => {
    const amount = 5_000_000n;

    simnet.callPublicFn(
      "recurring-payment",
      "deposit-funds",
      [Cl.uint(amount)],
      deployer
    );

    simnet.callPublicFn(
      "recurring-payment",
      "create-subscription",
      [
        Cl.uint(amount),
        Cl.uint(1),
        Cl.standardPrincipal(merchant),
      ],
      deployer
    );

    const cancelResponse = simnet.callPublicFn(
      "recurring-payment",
      "cancel-subscription",
      [],
      deployer
    );

    expect(cancelResponse.result).toBeOk(Cl.bool(true));
  });
});
