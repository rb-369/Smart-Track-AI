import { MongoMemoryServer } from "mongodb-memory-server";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import { buildApp } from "../src/app.js";
import { connectDb, disconnectDb } from "../src/db.js";
import { Account } from "../src/models/Account.js";
import { User } from "../src/models/User.js";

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

describe("Account routes", () => {
  let mongod: MongoMemoryServer;

  beforeAll(async () => {
    mongod = await MongoMemoryServer.create();
    await connectDb(mongod.getUri());
    await Account.init();
  }, 60_000);

  afterAll(async () => {
    await disconnectDb();
    await mongod.stop();
  });

  beforeEach(async () => {
    await Account.deleteMany({});
    await User.deleteMany({});
  });

  it("rejects unauthenticated requests with 401", async () => {
    const app = buildApp();

    const listRes = await app.inject({ method: "GET", url: "/api/accounts" });
    expect(listRes.statusCode).toBe(401);

    const createRes = await app.inject({
      method: "POST",
      url: "/api/accounts",
      payload: { bankName: "IOB", accountLast4: "XX52" },
    });
    expect(createRes.statusCode).toBe(401);

    const patchRes = await app.inject({
      method: "PATCH",
      url: "/api/accounts/507f1f77bcf86cd799439011/balance",
      payload: { manualBalance: 1000 },
    });
    expect(patchRes.statusCode).toBe(401);

    await app.close();
  });

  it("creates an account with default or initial manualBalance and validates input", async () => {
    const app = buildApp();
    const { accessToken, userId } = await registerUser(
      app,
      "alice@example.com",
      "Alice"
    );

    const badRes = await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${accessToken}` },
      payload: { bankName: "  ", accountLast4: "XX52" },
    });
    expect(badRes.statusCode).toBe(400);

    const createDefault = await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${accessToken}` },
      payload: { bankName: " IOB ", accountLast4: " XX52 " },
    });
    expect(createDefault.statusCode).toBe(201);
    const defaultBody = createDefault.json();
    expect(defaultBody.account).toMatchObject({
      userId,
      bankName: "IOB",
      accountLast4: "XX52",
      manualBalance: 0,
    });
    expect(typeof defaultBody.account.id).toBe("string");
    expect(typeof defaultBody.account.lastBalanceUpdatedAt).toBe("string");

    const createWithBalance = await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${accessToken}` },
      payload: {
        bankName: "HDFC",
        accountLast4: "XX19",
        manualBalance: 25400.75,
      },
    });
    expect(createWithBalance.statusCode).toBe(201);
    expect(createWithBalance.json().account.manualBalance).toBe(25400.75);

    await app.close();
  });

  it("lists accounts belonging only to the authenticated user sorted by createdAt", async () => {
    const app = buildApp();
    const userA = await registerUser(app, "a@example.com", "User A");
    const userB = await registerUser(app, "b@example.com", "User B");

    await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { bankName: "IOB", accountLast4: "XX52", manualBalance: 1000 },
    });
    await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userB.accessToken}` },
      payload: { bankName: "SBI", accountLast4: "XX01", manualBalance: 9999 },
    });
    await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { bankName: "HDFC", accountLast4: "XX19", manualBalance: 2000 },
    });

    const listA = await app.inject({
      method: "GET",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userA.accessToken}` },
    });
    expect(listA.statusCode).toBe(200);
    const accountsA = listA.json().accounts;
    expect(accountsA).toHaveLength(2);
    expect(accountsA[0].bankName).toBe("IOB");
    expect(accountsA[1].bankName).toBe("HDFC");
    expect(new Date(accountsA[0].createdAt).getTime()).toBeLessThanOrEqual(
      new Date(accountsA[1].createdAt).getTime()
    );

    const listB = await app.inject({
      method: "GET",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userB.accessToken}` },
    });
    expect(listB.statusCode).toBe(200);
    expect(listB.json().accounts).toHaveLength(1);
    expect(listB.json().accounts[0].bankName).toBe("SBI");

    await app.close();
  });

  it("returns 409 on duplicate account for the same user, but allows same bank/last4 for another user", async () => {
    const app = buildApp();
    const userA = await registerUser(app, "dupA@example.com", "Dup A");
    const userB = await registerUser(app, "dupB@example.com", "Dup B");

    const first = await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { bankName: "IOB", accountLast4: "XX52" },
    });
    expect(first.statusCode).toBe(201);

    const duplicate = await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { bankName: " IOB ", accountLast4: " XX52 " },
    });
    expect(duplicate.statusCode).toBe(409);

    const otherUser = await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userB.accessToken}` },
      payload: { bankName: "IOB", accountLast4: "XX52" },
    });
    expect(otherUser.statusCode).toBe(201);

    await app.close();
  });

  it("updates manualBalance and lastBalanceUpdatedAt for owner, and returns 404 for another user or invalid id", async () => {
    const app = buildApp();
    const userA = await registerUser(app, "owner@example.com", "Owner");
    const userB = await registerUser(app, "intruder@example.com", "Intruder");

    const created = await app.inject({
      method: "POST",
      url: "/api/accounts",
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { bankName: "IOB", accountLast4: "XX52", manualBalance: 500 },
    });
    const accountId: string = created.json().account.id;
    const initialUpdatedAt = new Date(
      created.json().account.lastBalanceUpdatedAt
    ).getTime();

    const badBalance = await app.inject({
      method: "PATCH",
      url: `/api/accounts/${accountId}/balance`,
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { manualBalance: "not-a-number" },
    });
    expect(badBalance.statusCode).toBe(400);

    const crossUserPatch = await app.inject({
      method: "PATCH",
      url: `/api/accounts/${accountId}/balance`,
      headers: { authorization: `Bearer ${userB.accessToken}` },
      payload: { manualBalance: 0 },
    });
    expect(crossUserPatch.statusCode).toBe(404);

    const invalidIdPatch = await app.inject({
      method: "PATCH",
      url: "/api/accounts/not-an-object-id/balance",
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { manualBalance: 1200 },
    });
    expect(invalidIdPatch.statusCode).toBe(404);

    const ownerPatch = await app.inject({
      method: "PATCH",
      url: `/api/accounts/${accountId}/balance`,
      headers: { authorization: `Bearer ${userA.accessToken}` },
      payload: { manualBalance: 42500.5 },
    });
    expect(ownerPatch.statusCode).toBe(200);
    const updatedAccount = ownerPatch.json().account;
    expect(updatedAccount.manualBalance).toBe(42500.5);
    expect(
      new Date(updatedAccount.lastBalanceUpdatedAt).getTime()
    ).toBeGreaterThanOrEqual(initialUpdatedAt);

    await app.close();
  });
});
