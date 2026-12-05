import { MongoMemoryServer } from "mongodb-memory-server";
import {
  afterAll,
  afterEach,
  beforeAll,
  beforeEach,
  describe,
  expect,
  it,
  vi,
} from "vitest";
import { buildApp } from "../src/app.js";
import { connectDb, disconnectDb } from "../src/db.js";
import { Account } from "../src/models/Account.js";
import { Transaction } from "../src/models/Transaction.js";
import { User } from "../src/models/User.js";
import { aiClient } from "../src/services/aiClient.js";

async function registerUser(
  app: ReturnType<typeof buildApp>,
  email: string,
  name: string
): Promise<{ userId: string; accessToken: string }> {
  const res = await app.inject({
    method: "POST",
    url: "/api/auth/register",
    payload: { email, password: "password123", name },
  });
  const body = res.json();
  return { userId: body.user.id, accessToken: body.accessToken };
}

describe("Transaction routes", () => {
  let mongod: MongoMemoryServer;

  beforeAll(async () => {
    mongod = await MongoMemoryServer.create();
    await connectDb(mongod.getUri());
    await Account.init();
    await Transaction.init();
  }, 60_000);

  afterAll(async () => {
    await disconnectDb();
    await mongod.stop();
  });

  beforeEach(async () => {
    await Transaction.deleteMany({});
    await Account.deleteMany({});
    await User.deleteMany({});
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it("rejects unauthenticated requests with 401", async () => {
    const app = buildApp();

    const syncRes = await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      payload: { transactions: [] },
    });
    expect(syncRes.statusCode).toBe(401);

    const listRes = await app.inject({
      method: "GET",
      url: "/api/transactions",
    });
    expect(listRes.statusCode).toBe(401);

    const patchRes = await app.inject({
      method: "PATCH",
      url: "/api/transactions/507f1f77bcf86cd799439011/context",
      payload: { note: "test" },
    });
    expect(patchRes.statusCode).toBe(401);

    await app.close();
  });

  it("syncs IOB SMS batch, skips duplicates idempotently, and calls aiClient", async () => {
    const categorizeSpy = vi
      .spyOn(aiClient, "categorize")
      .mockResolvedValueOnce({
        category: "Food & Dining",
        categorySource: "rule",
        categoryConfidence: 0.92,
      })
      .mockResolvedValueOnce({
        category: "Transfer",
        categorySource: "ml",
        categoryConfidence: 0.85,
      });
    const upsertRagSpy = vi
      .spyOn(aiClient, "upsertRag")
      .mockResolvedValue(undefined);

    const app = buildApp();
    const { accessToken, userId } = await registerUser(
      app,
      "sms@example.com",
      "SMS User"
    );

    const payload = {
      transactions: [
        {
          direction: "debit",
          amount: 245.5,
          currency: "INR",
          merchantRaw: "SWIGGY*ORDER",
          merchantNormalized: "Swiggy",
          refId: "6510001234",
          occurredAt: "2026-05-10T14:22:00.000Z",
          source: "bank_sms",
          rawSmsMasked: "Your IOB a/c XX52 debited by Rs.245.50 Ref 6510001234",
          rawSmsBalance: 14200.5,
          bankName: "IOB",
          accountLast4: "XX52",
        },
        {
          direction: "credit",
          amount: 1500,
          merchantRaw: "865xxxxx!ptyes",
          occurredAt: "2026-05-10T15:00:30.000Z",
          bankName: "IOB",
          accountLast4: "XX52",
        },
      ],
    };

    const firstSync = await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${accessToken}` },
      payload,
    });

    expect(firstSync.statusCode).toBe(200);
    const firstBody = firstSync.json();
    expect(firstBody.syncedCount).toBe(2);
    expect(firstBody.skippedDuplicates).toBe(0);
    expect(firstBody.transactions).toHaveLength(2);
    expect(firstBody.transactions[0]).toMatchObject({
      userId,
      direction: "debit",
      amount: 245.5,
      merchantRaw: "SWIGGY*ORDER",
      merchantNormalized: "Swiggy",
      refId: "6510001234",
      category: "Food & Dining",
      categorySource: "rule",
      categoryConfidence: 0.92,
      status: "needs_context",
    });
    expect(firstBody.transactions[0].accountId).toBeTruthy();
    expect(typeof firstBody.transactions[0].dedupeKey).toBe("string");
    expect(categorizeSpy).toHaveBeenCalledTimes(2);
    expect(upsertRagSpy).toHaveBeenCalledTimes(2);

    // Re-sync the same batch -> idempotent duplicate skip
    const secondSync = await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${accessToken}` },
      payload,
    });

    expect(secondSync.statusCode).toBe(200);
    const secondBody = secondSync.json();
    expect(secondBody.syncedCount).toBe(0);
    expect(secondBody.skippedDuplicates).toBe(2);
    expect(secondBody.transactions).toHaveLength(0);
    expect(categorizeSpy).toHaveBeenCalledTimes(2);

    await app.close();
  });

  it("auto-creates account and updates balance from rawSmsBalance or credit/debit delta without double-counting duplicates", async () => {
    vi.spyOn(aiClient, "categorize").mockResolvedValue({
      category: "Utilities",
      categorySource: "rule",
      categoryConfidence: 0.9,
    });
    vi.spyOn(aiClient, "upsertRag").mockResolvedValue(undefined);

    const app = buildApp();
    const { accessToken, userId } = await registerUser(
      app,
      "acct@example.com",
      "Account User"
    );

    const existingAccount = await Account.create({
      userId,
      bankName: "IOB",
      accountLast4: "XX52",
      manualBalance: 50000,
      lastBalanceUpdatedAt: new Date(),
    });

    const syncRes = await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        transactions: [
          {
            direction: "debit",
            amount: 499,
            merchantRaw: "JIO*PREPAID",
            refId: "REF-JIO-1",
            occurredAt: "2026-05-11T10:00:00.000Z",
            rawSmsBalance: 12000,
            bankName: "IOB",
            accountLast4: "XX52",
          },
          {
            direction: "credit",
            amount: 2500,
            merchantRaw: "rahul@okicici",
            refId: "REF-IN-1",
            occurredAt: "2026-05-11T11:00:00.000Z",
            bankName: "IOB",
            accountLast4: "XX52",
          },
        ],
      },
    });

    expect(syncRes.statusCode).toBe(200);
    expect(syncRes.json().transactions[0].accountId).toBe(
      existingAccount._id.toString()
    );

    const refreshedAccount = await Account.findById(existingAccount._id);
    expect(refreshedAccount?.manualBalance).toBe(14500);

    // Re-syncing the same transactions must not double-apply the balance delta
    const dupRes = await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        transactions: [
          {
            direction: "credit",
            amount: 2500,
            merchantRaw: "rahul@okicici",
            refId: "REF-IN-1",
            occurredAt: "2026-05-11T11:00:00.000Z",
            bankName: "IOB",
            accountLast4: "XX52",
          },
        ],
      },
    });
    expect(dupRes.json().skippedDuplicates).toBe(1);
    const afterDup = await Account.findById(existingAccount._id);
    expect(afterDup?.manualBalance).toBe(14500);

    await app.close();
  });

  it("degrades gracefully when AI service fetch fails during sync", async () => {
    const warnSpy = vi.spyOn(console, "warn").mockImplementation(() => {});
    vi.stubGlobal(
      "fetch",
      vi.fn().mockRejectedValue(new Error("ECONNREFUSED"))
    );

    const app = buildApp();
    const { accessToken } = await registerUser(
      app,
      "fallback@example.com",
      "Fallback User"
    );

    const res = await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        transactions: [
          {
            direction: "debit",
            amount: 120,
            merchantRaw: "LOCAL*SHOP",
            refId: "REF-LOCAL-1",
            occurredAt: "2026-05-12T08:00:00.000Z",
          },
        ],
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.syncedCount).toBe(1);
    expect(body.transactions[0]).toMatchObject({
      category: "Uncategorized",
      categorySource: "rule",
      categoryConfidence: 0,
      status: "needs_context",
    });
    expect(warnSpy).toHaveBeenCalled();

    await app.close();
  });

  it("filters transactions by status, category, accountId, date range and returns needsContextCount", async () => {
    vi.spyOn(aiClient, "categorize")
      .mockResolvedValueOnce({
        category: "Food & Dining",
        categorySource: "rule",
        categoryConfidence: 0.9,
      })
      .mockResolvedValueOnce({
        category: "Travel",
        categorySource: "rule",
        categoryConfidence: 0.88,
      });
    vi.spyOn(aiClient, "upsertRag").mockResolvedValue(undefined);

    const app = buildApp();
    const userA = await registerUser(app, "a@example.com", "User A");
    const userB = await registerUser(app, "b@example.com", "User B");

    await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: {
        transactions: [
          {
            direction: "debit",
            amount: 300,
            merchantRaw: "ZOMATO",
            refId: "R1",
            occurredAt: "2026-05-01T12:00:00.000Z",
            bankName: "IOB",
            accountLast4: "XX52",
          },
          {
            direction: "debit",
            amount: 800,
            merchantRaw: "UBER",
            refId: "R2",
            occurredAt: "2026-05-05T12:00:00.000Z",
            bankName: "HDFC",
            accountLast4: "XX19",
          },
        ],
      },
    });

    // Sync one for userB to verify multi-user isolation
    await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${userB.accessToken}` },
      payload: {
        transactions: [
          {
            direction: "debit",
            amount: 999,
            merchantRaw: "AMAZON",
            refId: "R3",
            occurredAt: "2026-05-06T12:00:00.000Z",
          },
        ],
      },
    });

    const allA = await app.inject({
      method: "GET",
      url: "/api/transactions",
      headers: { authorization: `Bearer ${userA.accessToken}` },
    });
    expect(allA.statusCode).toBe(200);
    expect(allA.json().transactions).toHaveLength(2);
    expect(allA.json().needsContextCount).toBe(2);
    // Sorted by occurredAt desc
    expect(allA.json().transactions[0].merchantRaw).toBe("UBER");

    const foodA = await app.inject({
      method: "GET",
      url: "/api/transactions?category=Food%20%26%20Dining&status=needs_context",
      headers: { authorization: `Bearer ${userA.accessToken}` },
    });
    expect(foodA.statusCode).toBe(200);
    expect(foodA.json().transactions).toHaveLength(1);
    expect(foodA.json().transactions[0].merchantRaw).toBe("ZOMATO");
    expect(foodA.json().needsContextCount).toBe(2);

    const dateFiltered = await app.inject({
      method: "GET",
      url: "/api/transactions?from=2026-05-03T00:00:00.000Z&to=2026-05-06T00:00:00.000Z",
      headers: { authorization: `Bearer ${userA.accessToken}` },
    });
    expect(dateFiltered.statusCode).toBe(200);
    expect(dateFiltered.json().transactions).toHaveLength(1);
    expect(dateFiltered.json().transactions[0].merchantRaw).toBe("UBER");

    await app.close();
  });

  it("updates transaction context, marks completed, re-embeds RAG, and enforces ownership", async () => {
    vi.spyOn(aiClient, "categorize").mockResolvedValue({
      category: "Uncategorized",
      categorySource: "rule",
      categoryConfidence: 0,
    });
    const upsertRagSpy = vi
      .spyOn(aiClient, "upsertRag")
      .mockResolvedValue(undefined);

    const app = buildApp();
    const owner = await registerUser(app, "owner@example.com", "Owner");
    const other = await registerUser(app, "other@example.com", "Other");

    const syncRes = await app.inject({
      method: "POST",
      url: "/api/transactions/sync",
      headers: { authorization: `Bearer ${owner.accessToken}` },
      payload: {
        transactions: [
          {
            direction: "debit",
            amount: 650,
            merchantRaw: "865xxxxx!ptyes",
            refId: "CTX-1",
            occurredAt: "2026-05-10T20:00:00.000Z",
          },
        ],
      },
    });
    const txId = syncRes.json().transactions[0].id;
    expect(upsertRagSpy).toHaveBeenCalledTimes(1);

    // Other user gets 404
    const forbiddenRes = await app.inject({
      method: "PATCH",
      url: `/api/transactions/${txId}/context`,
      headers: { authorization: `Bearer ${other.accessToken}` },
      payload: { note: "hijack" },
    });
    expect(forbiddenRes.statusCode).toBe(404);

    // Owner updates context + category
    const patchRes = await app.inject({
      method: "PATCH",
      url: `/api/transactions/${txId}/context`,
      headers: { authorization: `Bearer ${owner.accessToken}` },
      payload: {
        note: "Dinner with friends, split later",
        tags: ["dinner", "split"],
        category: "Food & Dining",
      },
    });
    expect(patchRes.statusCode).toBe(200);
    expect(patchRes.json().transaction).toMatchObject({
      id: txId,
      status: "completed",
      category: "Food & Dining",
      categorySource: "user",
      categoryConfidence: 1.0,
      userContext: {
        note: "Dinner with friends, split later",
        tags: ["dinner", "split"],
      },
    });
    expect(upsertRagSpy).toHaveBeenCalledTimes(2);

    const listRes = await app.inject({
      method: "GET",
      url: "/api/transactions?status=completed",
      headers: { authorization: `Bearer ${owner.accessToken}` },
    });
    expect(listRes.statusCode).toBe(200);
    expect(listRes.json().transactions).toHaveLength(1);
    expect(listRes.json().needsContextCount).toBe(0);

    await app.close();
  });

  it("triggers async retrainMl when completed count reaches 50", async () => {
    vi.spyOn(aiClient, "upsertRag").mockResolvedValue(undefined);
    const retrainSpy = vi
      .spyOn(aiClient, "retrainMl")
      .mockResolvedValue(undefined);

    const app = buildApp();
    const { accessToken, userId } = await registerUser(
      app,
      "ml@example.com",
      "ML User"
    );

    const seed = Array.from({ length: 49 }, (_, idx) => ({
      userId,
      direction: "debit" as const,
      amount: 100 + idx,
      merchantRaw: `MERCHANT_${idx}`,
      merchantNormalized: `Merchant ${idx}`,
      dedupeKey: `seed-key-${idx}`,
      occurredAt: new Date("2026-05-01T10:00:00.000Z"),
      category: "Food & Dining",
      categorySource: "user" as const,
      categoryConfidence: 1,
      status: "completed" as const,
    }));
    await Transaction.insertMany(seed);

    const fiftieth = await Transaction.create({
      userId,
      direction: "debit",
      amount: 250,
      merchantRaw: "MERCHANT_50",
      merchantNormalized: "Merchant 50",
      dedupeKey: "seed-key-50",
      occurredAt: new Date("2026-05-02T10:00:00.000Z"),
      status: "needs_context",
    });

    const patchRes = await app.inject({
      method: "PATCH",
      url: `/api/transactions/${fiftieth._id.toString()}/context`,
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        category: "Food & Dining",
        note: "50th labeled transaction",
      },
    });
    expect(patchRes.statusCode).toBe(200);

    // Allow microtask/async retrain check to settle
    await vi.waitFor(() => {
      expect(retrainSpy).toHaveBeenCalledTimes(1);
    });
    expect(retrainSpy.mock.calls[0][0]).toBe(userId);
    expect(retrainSpy.mock.calls[0][1]).toHaveLength(50);

    await app.close();
  });

  it("creates a manual transaction, filters with q search, updates balance, and reverses balance on delete", async () => {
    vi.spyOn(aiClient, "upsertRag").mockResolvedValue(undefined);
    const app = buildApp();
    const { accessToken, userId } = await registerUser(
      app,
      "manual@example.com",
      "Manual User"
    );

    const acc = await Account.create({
      userId,
      bankName: "HDFC",
      accountLast4: "9001",
      manualBalance: 10000,
    });

    const createRes = await app.inject({
      method: "POST",
      url: "/api/transactions",
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        direction: "debit",
        amount: 350,
        merchantRaw: "Blue Tokai Coffee",
        category: "Food & Dining",
        note: "Morning espresso",
        tags: ["#coffee"],
        accountId: acc._id.toString(),
      },
    });
    expect(createRes.statusCode).toBe(201);
    const createdTxId = createRes.json().transaction.id;
    expect(createRes.json().transaction.source).toBe("manual");

    const afterCreateAcc = await Account.findById(acc._id);
    expect(afterCreateAcc?.manualBalance).toBe(9650);

    const searchRes = await app.inject({
      method: "GET",
      url: "/api/transactions?q=espresso",
      headers: { authorization: `Bearer ${accessToken}` },
    });
    expect(searchRes.statusCode).toBe(200);
    expect(searchRes.json().transactions).toHaveLength(1);
    expect(searchRes.json().transactions[0].id).toBe(createdTxId);

    const delRes = await app.inject({
      method: "DELETE",
      url: `/api/transactions/${createdTxId}`,
      headers: { authorization: `Bearer ${accessToken}` },
    });
    expect(delRes.statusCode).toBe(200);

    const afterDeleteAcc = await Account.findById(acc._id);
    expect(afterDeleteAcc?.manualBalance).toBe(10000);

    await app.close();
  });
});
