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
import { Insight } from "../src/models/Insight.js";
import { Subscription } from "../src/models/Subscription.js";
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

describe("Analytics, Subscriptions & Insights routes", () => {
  let mongod: MongoMemoryServer;

  beforeAll(async () => {
    mongod = await MongoMemoryServer.create();
    await connectDb(mongod.getUri());
    await Transaction.init();
    await Subscription.init();
    await Insight.init();
  }, 120_000);

  afterAll(async () => {
    await disconnectDb();
    if (mongod) {
      await mongod.stop();
    }
  });

  beforeEach(async () => {
    await Insight.deleteMany({});
    await Subscription.deleteMany({});
    await Transaction.deleteMany({});
    await User.deleteMany({});
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it("rejects unauthenticated requests with 401", async () => {
    const app = buildApp();

    const overviewRes = await app.inject({
      method: "GET",
      url: "/api/analytics/overview",
    });
    expect(overviewRes.statusCode).toBe(401);

    const anomaliesRes = await app.inject({
      method: "GET",
      url: "/api/analytics/anomalies",
    });
    expect(anomaliesRes.statusCode).toBe(401);

    const subsRes = await app.inject({
      method: "GET",
      url: "/api/subscriptions",
    });
    expect(subsRes.statusCode).toBe(401);

    const askRes = await app.inject({
      method: "POST",
      url: "/api/insights/ask",
      payload: { question: "How much did I spend?" },
    });
    expect(askRes.statusCode).toBe(401);

    const insightsRes = await app.inject({
      method: "GET",
      url: "/api/insights",
    });
    expect(insightsRes.statusCode).toBe(401);

    await app.close();
  });

  it("computes overview aggregations, persists anomalies & upserts subscriptions from aiClient", async () => {
    const app = buildApp();
    const user1 = await registerUser(app, "u1@example.com", "User One");
    const user2 = await registerUser(app, "u2@example.com", "User Two");

    const tx1 = await Transaction.create({
      userId: user1.userId,
      direction: "debit",
      amount: 450,
      merchantRaw: "SWIGGY",
      merchantNormalized: "Swiggy",
      dedupeKey: "k1",
      occurredAt: new Date("2026-05-05T12:00:00.000Z"),
      category: "Food & Dining",
      status: "completed",
    });

    const tx2 = await Transaction.create({
      userId: user1.userId,
      direction: "debit",
      amount: 3500,
      merchantRaw: "APPLE STORE",
      merchantNormalized: "Apple Store",
      dedupeKey: "k2",
      occurredAt: new Date("2026-05-10T14:30:00.000Z"),
      category: "Shopping",
      status: "needs_context",
    });

    const tx3 = await Transaction.create({
      userId: user1.userId,
      direction: "debit",
      amount: 499,
      merchantRaw: "NETFLIX",
      merchantNormalized: "Netflix",
      dedupeKey: "k3",
      occurredAt: new Date("2026-05-10T18:00:00.000Z"),
      category: "Entertainment",
      status: "completed",
    });

    await Transaction.create({
      userId: user1.userId,
      direction: "credit",
      amount: 50000,
      merchantRaw: "ACME SALARY",
      merchantNormalized: "Acme Corp",
      dedupeKey: "k4",
      occurredAt: new Date("2026-05-01T09:00:00.000Z"),
      category: "Income",
      status: "completed",
    });

    // Different month - should not be included in 2026-05 aggregates
    await Transaction.create({
      userId: user1.userId,
      direction: "debit",
      amount: 999,
      merchantRaw: "OLD",
      merchantNormalized: "Old Merchant",
      dedupeKey: "k5",
      occurredAt: new Date("2026-04-20T09:00:00.000Z"),
      category: "Food & Dining",
      status: "needs_context",
    });

    // Different user - should be isolated
    await Transaction.create({
      userId: user2.userId,
      direction: "debit",
      amount: 8000,
      merchantRaw: "OTHER",
      merchantNormalized: "Other",
      dedupeKey: "k6",
      occurredAt: new Date("2026-05-05T12:00:00.000Z"),
      category: "Shopping",
      status: "needs_context",
    });

    const runAnalyticsSpy = vi
      .spyOn(aiClient, "runAnalytics")
      .mockResolvedValueOnce({
        forecast: {
          projectedSpend: 6200,
          currentSpend: 4449,
          method: "weighted_moving_average",
        },
        anomalies: [
          {
            transactionId: tx2._id.toString(),
            reason: "3.5x higher than your usual Shopping spend",
          },
        ],
        subscriptions: [
          {
            merchantNormalized: "Netflix",
            averageAmount: 499,
            cadenceDays: 30,
            nextExpectedDate: "2026-06-10T00:00:00.000Z",
            confidence: 0.95,
            transactionIds: [tx3._id.toString()],
          },
        ],
      });

    const res = await app.inject({
      method: "GET",
      url: "/api/analytics/overview?month=2026-05",
      headers: {
        authorization: `Bearer ${user1.accessToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();

    expect(body.month).toBe("2026-05");
    expect(body.totalSpend).toBe(4449);
    expect(body.totalCredit).toBe(50000);
    expect(body.needsContextCount).toBe(1);
    expect(body.categoryBreakdown).toEqual([
      { category: "Shopping", amount: 3500, count: 1 },
      { category: "Entertainment", amount: 499, count: 1 },
      { category: "Food & Dining", amount: 450, count: 1 },
    ]);
    expect(body.dailySeries).toEqual([
      { date: "2026-05-01", debit: 0, credit: 50000 },
      { date: "2026-05-05", debit: 450, credit: 0 },
      { date: "2026-05-10", debit: 3999, credit: 0 },
    ]);
    expect(body.forecast).toEqual({
      projectedSpend: 6200,
      currentSpend: 4449,
      method: "weighted_moving_average",
    });
    expect(body.anomalies).toHaveLength(1);
    expect(body.subscriptions).toHaveLength(1);
    expect(runAnalyticsSpy).toHaveBeenCalledTimes(1);

    // Verify anomaly persisted in DB
    const updatedTx2 = await Transaction.findById(tx2._id).lean();
    expect(updatedTx2?.isAnomaly).toBe(true);
    expect(updatedTx2?.anomalyReason).toBe(
      "3.5x higher than your usual Shopping spend"
    );

    // Verify subscription upserted in DB
    const subsInDb = await Subscription.find({ userId: user1.userId }).lean();
    expect(subsInDb).toHaveLength(1);
    expect(subsInDb[0].merchantNormalized).toBe("Netflix");
    expect(subsInDb[0].averageAmount).toBe(499);
    expect(subsInDb[0].cadenceDays).toBe(30);

    // Verify GET /api/analytics/anomalies
    const anomaliesRes = await app.inject({
      method: "GET",
      url: "/api/analytics/anomalies",
      headers: {
        authorization: `Bearer ${user1.accessToken}`,
      },
    });
    expect(anomaliesRes.statusCode).toBe(200);
    const anomaliesBody = anomaliesRes.json();
    expect(anomaliesBody.anomalies).toHaveLength(1);
    expect(anomaliesBody.anomalies[0].id).toBe(tx2._id.toString());
    expect(anomaliesBody.anomalies[0].isAnomaly).toBe(true);

    // Verify GET /api/subscriptions
    const subsRes = await app.inject({
      method: "GET",
      url: "/api/subscriptions",
      headers: {
        authorization: `Bearer ${user1.accessToken}`,
      },
    });
    expect(subsRes.statusCode).toBe(200);
    const subsBody = subsRes.json();
    expect(subsBody.subscriptions).toHaveLength(1);
    expect(subsBody.subscriptions[0].merchantNormalized).toBe("Netflix");
    expect(subsBody.subscriptions[0].transactionIds).toEqual([
      tx3._id.toString(),
    ]);

    // Verify GET /api/analytics/trends
    const trendsRes = await app.inject({
      method: "GET",
      url: "/api/analytics/trends?month=2026-05&months=3",
      headers: {
        authorization: `Bearer ${user1.accessToken}`,
      },
    });
    expect(trendsRes.statusCode).toBe(200);
    const trendsBody = trendsRes.json();
    expect(trendsBody.month).toBe("2026-05");
    expect(trendsBody.totalSpend).toBe(4449);
    expect(trendsBody.totalCredit).toBe(50000);
    expect(trendsBody.monthlyTrend).toHaveLength(3);
    expect(trendsBody.weeklyBreakdown.length).toBeGreaterThanOrEqual(4);
    expect(trendsBody.weekdayBreakdown).toHaveLength(7);
    expect(trendsBody.dailyHeatmap).toHaveLength(31);

    await app.close();
  });

  it("falls back to local run-rate forecast when aiClient.runAnalytics returns null", async () => {
    const app = buildApp();
    const user = await registerUser(app, "fallback@example.com", "Fallback");

    await Transaction.create({
      userId: user.userId,
      direction: "debit",
      amount: 1000,
      merchantRaw: "ZOMATO",
      merchantNormalized: "Zomato",
      dedupeKey: "fb-1",
      occurredAt: new Date("2026-04-15T12:00:00.000Z"),
      category: "Food & Dining",
      status: "completed",
    });

    vi.spyOn(aiClient, "runAnalytics").mockResolvedValueOnce(null);

    const res = await app.inject({
      method: "GET",
      url: "/api/analytics/overview?month=2026-04",
      headers: {
        authorization: `Bearer ${user.accessToken}`,
      },
    });

    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.totalSpend).toBe(1000);
    expect(body.forecast.method).toBe("run_rate_fallback");
    expect(body.forecast.currentSpend).toBe(1000);
    expect(body.anomalies).toEqual([]);
    expect(body.subscriptions).toEqual([]);

    await app.close();
  });

  it("asks insights via aiClient, persists Insight with citedTransactionIds, and lists history", async () => {
    const app = buildApp();
    const user1 = await registerUser(app, "rag1@example.com", "Rag One");
    const user2 = await registerUser(app, "rag2@example.com", "Rag Two");

    const tx = await Transaction.create({
      userId: user1.userId,
      direction: "debit",
      amount: 1250,
      merchantRaw: "SWIGGY",
      merchantNormalized: "Swiggy",
      dedupeKey: "rag-1",
      occurredAt: new Date("2026-05-12T20:00:00.000Z"),
      category: "Food & Dining",
      status: "completed",
      userContext: {
        note: "Dinner with friends",
        tags: ["dinner", "friends"],
        updatedAt: new Date(),
      },
    });

    // Another user's insight (should not appear in user1's GET /api/insights)
    await Insight.create({
      userId: user2.userId,
      type: "qa",
      title: "Other user question",
      narrative: "Other user answer",
      citedTransactionIds: [],
      period: "2026-05",
    });

    const askSpy = vi
      .spyOn(aiClient, "askInsights")
      .mockResolvedValueOnce({
        answer:
          "You spent INR 1250 on Food & Dining at Swiggy for dinner with friends.",
        citedTransactionIds: [tx._id.toString()],
        modelName: "smart-track-qwen",
        provider: "local",
      });

    const askRes = await app.inject({
      method: "POST",
      url: "/api/insights/ask",
      headers: {
        authorization: `Bearer ${user1.accessToken}`,
      },
      payload: {
        question: "How much did I spend on food with friends?",
        month: "2026-05",
      },
    });

    expect(askRes.statusCode).toBe(200);
    const askBody = askRes.json();
    expect(askBody.answer).toBe(
      "You spent INR 1250 on Food & Dining at Swiggy for dinner with friends."
    );
    expect(askBody.citedTransactionIds).toEqual([tx._id.toString()]);
    expect(askBody.modelName).toBe("smart-track-qwen");
    expect(askBody.provider).toBe("local");
    expect(askBody.insight.modelName).toBe("smart-track-qwen");
    expect(askBody.insight.type).toBe("qa");
    expect(askBody.insight.title).toBe(
      "How much did I spend on food with friends?"
    );
    expect(askBody.insight.period).toBe("2026-05");
    expect(askBody.insight.citedTransactionIds).toEqual([tx._id.toString()]);

    expect(askSpy).toHaveBeenCalledTimes(1);
    const [calledUserId, calledQuestion, calledAggregates] =
      askSpy.mock.calls[0];
    expect(calledUserId).toBe(user1.userId);
    expect(calledQuestion).toBe("How much did I spend on food with friends?");
    expect(calledAggregates.totalSpend).toBe(1250);

    // Verify Insight persisted in MongoDB
    const insightsInDb = await Insight.find({ userId: user1.userId }).lean();
    expect(insightsInDb).toHaveLength(1);
    expect(insightsInDb[0].narrative).toBe(
      "You spent INR 1250 on Food & Dining at Swiggy for dinner with friends."
    );
    expect(insightsInDb[0].citedTransactionIds.map(String)).toEqual([
      tx._id.toString(),
    ]);

    // Verify GET /api/insights returns user1's history sorted desc
    const listRes = await app.inject({
      method: "GET",
      url: "/api/insights",
      headers: {
        authorization: `Bearer ${user1.accessToken}`,
      },
    });
    expect(listRes.statusCode).toBe(200);
    const listBody = listRes.json();
    expect(listBody.insights).toHaveLength(1);
    expect(listBody.insights[0].id).toBe(askBody.insight.id);
    expect(listBody.insights[0].citedTransactionIds).toEqual([
      tx._id.toString(),
    ]);

    await app.close();
  });
});
