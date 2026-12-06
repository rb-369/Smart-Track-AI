import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import mongoose from "mongoose";
import { z } from "zod";
import { authMiddleware } from "../middleware/auth.js";
import {
  Subscription,
  type ISubscription,
  type SubscriptionDocument,
} from "../models/Subscription.js";
import { Transaction } from "../models/Transaction.js";
import { aiClient } from "../services/aiClient.js";
import {
  MONTH_REGEX,
  computeAnalyticsTrends,
  computeMonthlyAggregates,
  computeRunRateForecast,
  getDefaultMonth,
  serializeTransaction,
} from "../services/analyticsHelpers.js";

const overviewQuerySchema = z.object({
  month: z
    .string()
    .trim()
    .regex(MONTH_REGEX, "Invalid month format (expected YYYY-MM)")
    .optional(),
});

function serializeSubscription(
  sub: SubscriptionDocument | (ISubscription & { _id: mongoose.Types.ObjectId })
) {
  const txIds = Array.isArray(sub.transactionIds)
    ? sub.transactionIds.map((id) => String(id))
    : [];

  return {
    id: String(sub._id),
    userId: String(sub.userId),
    merchantNormalized: sub.merchantNormalized,
    averageAmount: sub.averageAmount,
    cadenceDays: sub.cadenceDays,
    nextExpectedDate: sub.nextExpectedDate,
    confidence: sub.confidence,
    transactionIds: txIds,
    createdAt: sub.createdAt,
    updatedAt: sub.updatedAt,
  };
}

async function persistAnomalies(
  userId: string,
  anomalies: unknown[]
): Promise<void> {
  const ops: Promise<unknown>[] = [];

  for (const item of anomalies) {
    if (typeof item !== "object" || item === null) continue;
    const record = item as Record<string, unknown>;
    const rawId =
      typeof record.transactionId === "string"
        ? record.transactionId
        : typeof record.id === "string"
          ? record.id
          : null;

    if (!rawId || !mongoose.Types.ObjectId.isValid(rawId)) continue;

    const reason =
      typeof record.reason === "string" && record.reason.trim().length > 0
        ? record.reason.trim()
        : typeof record.anomalyReason === "string" &&
            record.anomalyReason.trim().length > 0
          ? record.anomalyReason.trim()
          : "Unusual spending detected";

    ops.push(
      Transaction.updateOne(
        { _id: rawId, userId },
        { $set: { isAnomaly: true, anomalyReason: reason } }
      )
    );
  }

  if (ops.length > 0) {
    await Promise.all(ops);
  }
}

async function upsertSubscriptions(
  userId: string,
  subscriptions: unknown[]
): Promise<void> {
  const ops: Promise<unknown>[] = [];

  for (const item of subscriptions) {
    if (typeof item !== "object" || item === null) continue;
    const record = item as Record<string, unknown>;

    const merchantNormalized =
      typeof record.merchantNormalized === "string"
        ? record.merchantNormalized.trim()
        : "";
    const averageAmount = Number(record.averageAmount);
    const cadenceDays = Number(record.cadenceDays);
    const nextExpectedDate = new Date(
      record.nextExpectedDate as string | number | Date
    );
    const confidence =
      typeof record.confidence === "number" && Number.isFinite(record.confidence)
        ? record.confidence
        : 0.8;

    if (
      !merchantNormalized ||
      !Number.isFinite(averageAmount) ||
      !Number.isFinite(cadenceDays) ||
      Number.isNaN(nextExpectedDate.getTime())
    ) {
      continue;
    }

    const transactionIds = Array.isArray(record.transactionIds)
      ? record.transactionIds
          .filter(
            (id): id is string =>
              typeof id === "string" && mongoose.Types.ObjectId.isValid(id)
          )
          .map((id) => new mongoose.Types.ObjectId(id))
      : [];

    ops.push(
      Subscription.findOneAndUpdate(
        { userId, merchantNormalized },
        {
          $set: {
            averageAmount,
            cadenceDays,
            nextExpectedDate,
            confidence,
            transactionIds,
          },
        },
        { upsert: true, returnDocument: "after" }
      )
    );
  }

  if (ops.length > 0) {
    await Promise.all(ops);
  }
}

/**
 * Register analytics & subscription routes under `/api`.
 */
export async function analyticsRoutes(app: FastifyInstance): Promise<void> {
  app.addHook("preHandler", authMiddleware);

  app.get(
    "/analytics/overview",
    async (request: FastifyRequest, reply: FastifyReply) => {
      const parsed = overviewQuerySchema.safeParse(request.query);
      if (!parsed.success) {
        return reply.code(400).send({
          error: "Validation failed",
          details: parsed.error.flatten().fieldErrors,
        });
      }

      const userId = request.userId!;
      const month = parsed.data.month ?? getDefaultMonth();

      const aggregates = await computeMonthlyAggregates(userId, month);
      const recentTxs = await Transaction.find({ userId })
        .sort({ occurredAt: -1 })
        .limit(500)
        .lean();

      const serializedTxs = recentTxs.map((tx) => serializeTransaction(tx));

      const aiResult = await aiClient.runAnalytics(userId, serializedTxs);
      const fallbackForecast = computeRunRateForecast(
        month,
        aggregates.totalSpend
      );

      let forecast: unknown = fallbackForecast;
      let anomalies: unknown[] = [];
      let subscriptions: unknown[] = [];

      if (aiResult !== null) {
        const rawForecast = aiResult.forecast;
        if (rawForecast && typeof rawForecast === "object") {
          const f = { ...(rawForecast as Record<string, unknown>) };
          if (f.projectedSpend === undefined && f.projectedTotal !== undefined) {
            f.projectedSpend = f.projectedTotal;
          }
          forecast = f;
        } else {
          forecast = fallbackForecast;
        }
        anomalies = Array.isArray(aiResult.anomalies) ? aiResult.anomalies : [];
        subscriptions = Array.isArray(aiResult.subscriptions)
          ? aiResult.subscriptions
          : [];

        await Promise.all([
          persistAnomalies(userId, anomalies),
          upsertSubscriptions(userId, subscriptions),
        ]);
      }

      return reply.code(200).send({
        ...aggregates,
        forecast,
        anomalies,
        subscriptions,
      });
    }
  );

  app.get(
    "/analytics/trends",
    async (request: FastifyRequest, reply: FastifyReply) => {
      const queryParsed = z
        .object({
          month: z
            .string()
            .trim()
            .regex(MONTH_REGEX, "Invalid month format (expected YYYY-MM)")
            .optional(),
          months: z.coerce.number().int().min(1).max(12).default(6),
        })
        .safeParse(request.query);
      if (!queryParsed.success) {
        return reply.code(400).send({
          error: "Validation failed",
          details: queryParsed.error.flatten().fieldErrors,
        });
      }

      const month = queryParsed.data.month ?? getDefaultMonth();
      const trends = await computeAnalyticsTrends(
        request.userId!,
        month,
        queryParsed.data.months
      );
      return reply.code(200).send(trends);
    }
  );

  app.get(
    "/analytics/anomalies",
    async (request: FastifyRequest, reply: FastifyReply) => {
      const userId = request.userId!;
      const anomalies = await Transaction.find({ userId, isAnomaly: true })
        .sort({ occurredAt: -1 })
        .lean();

      return reply.code(200).send({
        anomalies: anomalies.map((tx) => serializeTransaction(tx)),
      });
    }
  );

  app.get(
    "/subscriptions",
    async (request: FastifyRequest, reply: FastifyReply) => {
      const userId = request.userId!;
      const subscriptions = await Subscription.find({ userId })
        .sort({ nextExpectedDate: 1 })
        .lean();

      return reply.code(200).send({
        subscriptions: subscriptions.map((sub) => serializeSubscription(sub)),
      });
    }
  );
}
