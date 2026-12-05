import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import mongoose from "mongoose";
import { z } from "zod";
import { authMiddleware } from "../middleware/auth.js";
import {
  Insight,
  type IInsight,
  type InsightDocument,
} from "../models/Insight.js";
import { Transaction } from "../models/Transaction.js";
import { aiClient } from "../services/aiClient.js";
import {
  MONTH_REGEX,
  computeMonthlyAggregates,
  computeRunRateForecast,
  getDefaultMonth,
  serializeTransaction,
} from "../services/analyticsHelpers.js";

const askInsightSchema = z.object({
  question: z.string().trim().min(1),
  month: z
    .string()
    .trim()
    .regex(MONTH_REGEX, "Invalid month format (expected YYYY-MM)")
    .optional(),
});

function serializeInsight(
  insight: InsightDocument | (IInsight & { _id: mongoose.Types.ObjectId })
) {
  const obj: IInsight & { _id: mongoose.Types.ObjectId } =
    typeof (insight as InsightDocument).toObject === "function"
      ? (insight as InsightDocument).toObject()
      : insight;

  const citedIds = Array.isArray(obj.citedTransactionIds)
    ? obj.citedTransactionIds.map((id: unknown) => String(id))
    : [];

  return {
    id: String(obj._id),
    userId: String(obj.userId),
    type: obj.type,
    title: obj.title,
    narrative: obj.narrative,
    citedTransactionIds: citedIds,
    period: obj.period,
    modelName: obj.modelName ?? "",
    provider: obj.provider ?? "",
    createdAt: obj.createdAt,
  };
}

/**
 * Register explainable RAG insights routes under `/api/insights`.
 */
export async function insightRoutes(app: FastifyInstance): Promise<void> {
  app.addHook("preHandler", authMiddleware);

  app.post("/ask", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = askInsightSchema.safeParse(request.body);
    if (!parsed.success) {
      return reply.code(400).send({
        error: "Validation failed",
        details: parsed.error.flatten().fieldErrors,
      });
    }

    const userId = request.userId!;
    const { question } = parsed.data;
    const month = parsed.data.month ?? getDefaultMonth();

    const aggregates = await computeMonthlyAggregates(userId, month);
    const recentTxs = await Transaction.find({ userId })
      .sort({ occurredAt: -1 })
      .limit(500)
      .lean();

    const serializedTxs = recentTxs.map((tx) => serializeTransaction(tx));
    const forecast = computeRunRateForecast(month, aggregates.totalSpend);
    const monthTxCount = aggregates.categoryBreakdown.reduce(
      (acc, item) => acc + item.count,
      0
    );

    const [yStr, mStr] = month.split("-");
    const prevDate = new Date(Date.UTC(Number(yStr), Number(mStr) - 2, 1));
    const prevMonth = prevDate.toISOString().slice(0, 7);
    const prevAggregates = await computeMonthlyAggregates(userId, prevMonth);

    const aiResult = await aiClient.askInsights(
      userId,
      question,
      {
        ...aggregates,
        forecast,
        debitTransactionCount: monthTxCount,
        totalTransactionCount: serializedTxs.length,
        previousMonth: {
          month: prevMonth,
          totalSpend: prevAggregates.totalSpend,
          totalCredit: prevAggregates.totalCredit,
        },
      },
      serializedTxs
    );

    const fallbackAnswer = `For ${month}, total spend was INR ${aggregates.totalSpend.toFixed(2)} and total credit was INR ${aggregates.totalCredit.toFixed(2)}.`;
    const answer =
      aiResult &&
      typeof aiResult.answer === "string" &&
      aiResult.answer.trim().length > 0
        ? aiResult.answer.trim()
        : aiResult &&
            typeof aiResult.narrative === "string" &&
            aiResult.narrative.trim().length > 0
          ? aiResult.narrative.trim()
          : fallbackAnswer;

    const modelName =
      aiResult && typeof aiResult.modelName === "string"
        ? aiResult.modelName.trim()
        : "aggregates-fallback";
    const provider =
      aiResult && typeof aiResult.provider === "string"
        ? aiResult.provider.trim()
        : "fallback";

    const rawCited = Array.isArray(aiResult?.citedTransactionIds)
      ? aiResult.citedTransactionIds
      : [];

    const validCitedStrings = Array.from(
      new Set(
        rawCited.filter(
          (id): id is string =>
            typeof id === "string" && mongoose.Types.ObjectId.isValid(id)
        )
      )
    );
    const citedObjectIds = validCitedStrings.map(
      (id) => new mongoose.Types.ObjectId(id)
    );

    const insight = await Insight.create({
      userId,
      type: "qa",
      title: question,
      narrative: answer,
      citedTransactionIds: citedObjectIds,
      period: month,
      modelName,
      provider,
    });

    return reply.code(200).send({
      insight: serializeInsight(insight),
      answer,
      citedTransactionIds: validCitedStrings,
      modelName,
      provider,
    });
  });

  app.get("/", async (request: FastifyRequest, reply: FastifyReply) => {
    const userId = request.userId!;
    const insights = await Insight.find({ userId })
      .sort({ createdAt: -1 })
      .limit(30)
      .lean();

    return reply.code(200).send({
      insights: insights.map((insight) => serializeInsight(insight)),
    });
  });
}
