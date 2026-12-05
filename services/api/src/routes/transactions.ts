import { createHash, randomUUID } from "node:crypto";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import mongoose from "mongoose";
import { z } from "zod";
import { authMiddleware } from "../middleware/auth.js";
import { Account } from "../models/Account.js";
import { Transaction, type TransactionDocument } from "../models/Transaction.js";
import { aiClient } from "../services/aiClient.js";

const syncTransactionItemSchema = z.object({
  direction: z.enum(["debit", "credit"]),
  amount: z.number().finite().positive(),
  currency: z.string().trim().min(1).optional(),
  merchantRaw: z.string().trim().min(1),
  merchantNormalized: z.string().trim().optional(),
  refId: z.string().trim().min(1).nullable().optional(),
  dedupeKey: z.string().trim().min(1).optional(),
  occurredAt: z.coerce.date(),
  source: z.enum(["bank_sms", "manual"]).optional(),
  rawSmsMasked: z.string().optional(),
  rawSmsBalance: z.number().finite().nullable().optional(),
  bankName: z.string().trim().min(1).optional(),
  accountLast4: z.string().trim().min(1).optional(),
});

const syncBodySchema = z.object({
  transactions: z.array(syncTransactionItemSchema).max(200),
});

const listQuerySchema = z.object({
  status: z.enum(["needs_context", "completed"]).optional(),
  category: z.string().trim().min(1).optional(),
  accountId: z
    .string()
    .trim()
    .min(1)
    .refine((val) => mongoose.Types.ObjectId.isValid(val), "Invalid accountId")
    .optional(),
  from: z.coerce.date().optional(),
  to: z.coerce.date().optional(),
  limit: z.coerce.number().int().min(1).max(200).default(50),
  offset: z.coerce.number().int().min(0).default(0),
  q: z.string().trim().min(1).optional(),
});

const createManualTxSchema = z.object({
  direction: z.enum(["debit", "credit"]),
  amount: z.number().finite().positive(),
  merchantRaw: z.string().trim().min(1),
  category: z.string().trim().min(1).optional(),
  note: z.string().trim().optional(),
  tags: z.array(z.string().trim().min(1)).optional(),
  accountId: z
    .string()
    .trim()
    .refine((val) => mongoose.Types.ObjectId.isValid(val), "Invalid accountId")
    .optional(),
  occurredAt: z.coerce.date().optional(),
});

const patchContextBodySchema = z.object({
  note: z.string().trim().optional(),
  tags: z.array(z.string().trim().min(1)).optional(),
  category: z.string().trim().min(1).optional(),
});

const patchTransactionBodySchema = z.object({
  direction: z.enum(["debit", "credit"]).optional(),
  amount: z.number().finite().positive().optional(),
  merchantRaw: z.string().trim().min(1).optional(),
  merchantNormalized: z.string().trim().min(1).optional(),
  category: z.string().trim().min(1).optional(),
  occurredAt: z.coerce.date().optional(),
  note: z.string().trim().optional(),
  tags: z.array(z.string().trim().min(1)).optional(),
});

type SyncTransactionItem = z.infer<typeof syncTransactionItemSchema>;

function sendValidationError(reply: FastifyReply, error: z.ZodError) {
  return reply.code(400).send({
    error: "Validation failed",
    details: error.flatten().fieldErrors,
  });
}

function isDuplicateKeyError(err: unknown): boolean {
  return (
    typeof err === "object" &&
    err !== null &&
    "code" in err &&
    (err as { code?: number }).code === 11000
  );
}

function floorMinute(date: Date): number {
  return Math.floor(date.getTime() / 60_000);
}

function computeDedupeKey(userId: string, item: SyncTransactionItem): string {
  if (item.dedupeKey) {
    return item.dedupeKey;
  }

  const raw = item.refId
    ? `${userId}|${item.refId}|${item.amount}|${item.direction}`
    : `${userId}|${item.accountLast4 ?? ""}|${item.amount}|${item.direction}|${floorMinute(item.occurredAt)}`;

  return createHash("sha256").update(raw).digest("hex");
}

async function resolveAccountId(
  userId: string,
  bankName?: string,
  accountLast4?: string
): Promise<mongoose.Types.ObjectId | null> {
  if (!bankName || !accountLast4) {
    return null;
  }

  try {
    const account = await Account.findOneAndUpdate(
      { userId, bankName, accountLast4 },
      {
        $setOnInsert: {
          userId,
          bankName,
          accountLast4,
          manualBalance: 0,
          lastBalanceUpdatedAt: new Date(),
        },
      },
      { upsert: true, returnDocument: "after" }
    );
    return account._id;
  } catch (err) {
    if (isDuplicateKeyError(err)) {
      const existing = await Account.findOne({ userId, bankName, accountLast4 });
      return existing ? existing._id : null;
    }
    throw err;
  }
}

async function recategorizeUncategorizedForUser(userId: string): Promise<number> {
  const uncategorized = await Transaction.find({
    userId,
    category: "Uncategorized",
  }).limit(50);
  if (uncategorized.length === 0) {
    return 0;
  }

  let updated = 0;
  for (const tx of uncategorized) {
    const catRes = await aiClient.categorize({
      userId,
      merchantRaw: tx.merchantRaw,
      merchantNormalized: tx.merchantNormalized,
      amount: tx.amount,
      direction: tx.direction,
    });
    if (catRes?.category && catRes.category !== "Uncategorized") {
      tx.category = catRes.category;
      tx.categoryConfidence = catRes.categoryConfidence;
      tx.categorySource = catRes.categorySource;
      await tx.save();
      await aiClient.upsertRag(userId, serializeTransaction(tx));
      updated += 1;
    }
  }
  return updated;
}

function serializeTransaction(tx: TransactionDocument) {
  return {
    id: tx._id.toString(),
    userId: tx.userId.toString(),
    accountId: tx.accountId ? tx.accountId.toString() : null,
    direction: tx.direction,
    amount: tx.amount,
    currency: tx.currency,
    merchantRaw: tx.merchantRaw,
    merchantNormalized: tx.merchantNormalized,
    refId: tx.refId,
    dedupeKey: tx.dedupeKey,
    occurredAt: tx.occurredAt,
    source: tx.source,
    rawSmsMasked: tx.rawSmsMasked,
    rawSmsBalance: tx.rawSmsBalance,
    category: tx.category,
    categorySource: tx.categorySource,
    categoryConfidence: tx.categoryConfidence,
    status: tx.status,
    userContext: {
      note: tx.userContext?.note ?? "",
      tags: tx.userContext?.tags ?? [],
      updatedAt: tx.userContext?.updatedAt ?? tx.createdAt,
    },
    isAnomaly: tx.isAnomaly,
    anomalyReason: tx.anomalyReason,
    createdAt: tx.createdAt,
    updatedAt: tx.updatedAt,
  };
}

async function maybeTriggerRetrain(userId: string): Promise<void> {
  const completedCount = await Transaction.countDocuments({
    userId,
    status: "completed",
  });

  if (completedCount >= 50 && completedCount % 10 === 0) {
    const labeled = await Transaction.find({
      userId,
      status: "completed",
    }).sort({ occurredAt: -1 });
    await aiClient.retrainMl(
      userId,
      labeled.map((tx) => serializeTransaction(tx))
    );
  }
}

/**
 * Register transaction routes under `/api/transactions`.
 */
export async function transactionRoutes(app: FastifyInstance): Promise<void> {
  app.addHook("preHandler", authMiddleware);

  app.post("/sync", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = syncBodySchema.safeParse(request.body);
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    const userId = request.userId!;
    const syncedTransactions: ReturnType<typeof serializeTransaction>[] = [];
    let skippedDuplicates = 0;

    for (const item of parsed.data.transactions) {
      const dedupeKey = computeDedupeKey(userId, item);

      const existing = await Transaction.findOne({ userId, dedupeKey }).lean();
      if (existing) {
        skippedDuplicates += 1;
        continue;
      }

      const accountId = await resolveAccountId(
        userId,
        item.bankName,
        item.accountLast4
      );
      const merchantNormalized = item.merchantNormalized ?? item.merchantRaw;

      const categorization = await aiClient.categorize({
        userId,
        merchantRaw: item.merchantRaw,
        merchantNormalized,
        amount: item.amount,
        direction: item.direction,
      });

      const tx = new Transaction({
        userId,
        accountId,
        direction: item.direction,
        amount: item.amount,
        currency: item.currency ?? "INR",
        merchantRaw: item.merchantRaw,
        merchantNormalized,
        refId: item.refId ?? null,
        dedupeKey,
        occurredAt: item.occurredAt,
        source: item.source ?? "bank_sms",
        rawSmsMasked: item.rawSmsMasked ?? "",
        rawSmsBalance: item.rawSmsBalance ?? null,
        category: categorization.category,
        categorySource: categorization.categorySource,
        categoryConfidence: categorization.categoryConfidence,
        status: "needs_context",
      });

      try {
        await tx.save();
      } catch (err) {
        if (isDuplicateKeyError(err)) {
          skippedDuplicates += 1;
          continue;
        }
        throw err;
      }

      if (accountId) {
        if (typeof item.rawSmsBalance === "number") {
          await Account.updateOne(
            { _id: accountId, userId },
            {
              $set: {
                manualBalance: item.rawSmsBalance,
                lastBalanceUpdatedAt: new Date(),
              },
            }
          );
        } else {
          const delta = item.direction === "credit" ? item.amount : -item.amount;
          await Account.updateOne(
            { _id: accountId, userId },
            {
              $inc: { manualBalance: delta },
              $set: { lastBalanceUpdatedAt: new Date() },
            }
          );
        }
      }

      const serialized = serializeTransaction(tx);
      syncedTransactions.push(serialized);
      await aiClient.upsertRag(userId, serialized);
    }

    await recategorizeUncategorizedForUser(userId);

    return reply.code(200).send({
      syncedCount: syncedTransactions.length,
      skippedDuplicates,
      transactions: syncedTransactions,
    });
  });

  app.post("/recategorize", async (request: FastifyRequest, reply: FastifyReply) => {
    const userId = request.userId!;
    const updatedCount = await recategorizeUncategorizedForUser(userId);
    return reply.code(200).send({ updatedCount });
  });

  app.get("/", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = listQuerySchema.safeParse(request.query);
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    const userId = request.userId!;
    const { status, category, accountId, from, to, limit, offset, q } = parsed.data;

    const filter: Record<string, unknown> = { userId };
    if (status) {
      filter.status = status;
    }
    if (category) {
      filter.category = category;
    }
    if (accountId) {
      filter.accountId = accountId;
    }
    if (from || to) {
      const occurredAtFilter: Record<string, Date> = {};
      if (from) occurredAtFilter.$gte = from;
      if (to) occurredAtFilter.$lte = to;
      filter.occurredAt = occurredAtFilter;
    }
    if (q) {
      const escaped = q.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      const regex = new RegExp(escaped, "i");
      filter.$or = [
        { merchantRaw: regex },
        { merchantNormalized: regex },
        { category: regex },
        { "userContext.note": regex },
        { "userContext.tags": regex },
      ];
    }

    const [transactions, needsContextCount] = await Promise.all([
      Transaction.find(filter)
        .sort({ occurredAt: -1, _id: -1 })
        .skip(offset)
        .limit(limit),
      Transaction.countDocuments({ userId, status: "needs_context" }),
    ]);

    return reply.code(200).send({
      transactions: transactions.map(serializeTransaction),
      needsContextCount,
    });
  });

  app.post("/", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = createManualTxSchema.safeParse(request.body);
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    const userId = request.userId!;
    const {
      direction,
      amount,
      merchantRaw,
      category,
      note,
      tags,
      accountId,
      occurredAt,
    } = parsed.data;

    let resolvedAccountId: mongoose.Types.ObjectId | null = null;
    if (accountId) {
      const ownedAcc = await Account.findOne({ _id: accountId, userId });
      if (!ownedAcc) {
        return reply.code(404).send({ error: "Account not found" });
      }
      resolvedAccountId = ownedAcc._id;
    }

    let resolvedCategory = category;
    let categorySource: "user" | "rule" | "ml" | "llm" = "user";
    let categoryConfidence = 1.0;

    if (!resolvedCategory) {
      const aiCat = await aiClient.categorize({
        userId,
        merchantRaw,
        merchantNormalized: merchantRaw,
        amount,
        direction,
      });
      resolvedCategory = aiCat.category;
      categorySource = aiCat.categorySource;
      categoryConfidence = aiCat.categoryConfidence;
    }

    const tx = new Transaction({
      userId,
      accountId: resolvedAccountId,
      direction,
      amount,
      currency: "INR",
      merchantRaw,
      merchantNormalized: merchantRaw,
      refId: null,
      dedupeKey: `manual_${randomUUID()}`,
      occurredAt: occurredAt ?? new Date(),
      source: "manual",
      rawSmsMasked: "",
      rawSmsBalance: null,
      category: resolvedCategory,
      categorySource,
      categoryConfidence,
      status: "completed",
      userContext: {
        note: note ?? "",
        tags: tags ?? [],
        updatedAt: new Date(),
      },
    });
    await tx.save();

    if (resolvedAccountId) {
      const delta = direction === "credit" ? amount : -amount;
      await Account.updateOne(
        { _id: resolvedAccountId, userId },
        { $inc: { manualBalance: delta }, $set: { lastBalanceUpdatedAt: new Date() } }
      );
    }

    const serialized = serializeTransaction(tx);
    await aiClient.upsertRag(userId, serialized);

    return reply.code(201).send({ transaction: serialized });
  });

  app.patch(
    "/:id",
    async (
      request: FastifyRequest<{ Params: { id: string } }>,
      reply: FastifyReply
    ) => {
      const parsed = patchTransactionBodySchema.safeParse(request.body);
      if (!parsed.success) {
        return sendValidationError(reply, parsed.error);
      }

      const { id } = request.params;
      if (!mongoose.Types.ObjectId.isValid(id)) {
        return reply.code(404).send({ error: "Transaction not found" });
      }

      const userId = request.userId!;
      const existing = await Transaction.findOne({ _id: id, userId });
      if (!existing) {
        return reply.code(404).send({ error: "Transaction not found" });
      }

      const oldDelta =
        existing.direction === "credit" ? existing.amount : -existing.amount;

      if (parsed.data.direction !== undefined) {
        existing.direction = parsed.data.direction;
      }
      if (parsed.data.amount !== undefined) {
        existing.amount = parsed.data.amount;
      }
      if (parsed.data.merchantRaw !== undefined) {
        existing.merchantRaw = parsed.data.merchantRaw;
        if (parsed.data.merchantNormalized === undefined) {
          existing.merchantNormalized = parsed.data.merchantRaw;
        }
      }
      if (parsed.data.merchantNormalized !== undefined) {
        existing.merchantNormalized = parsed.data.merchantNormalized;
      }
      if (parsed.data.occurredAt !== undefined) {
        existing.occurredAt = parsed.data.occurredAt;
      }
      if (parsed.data.category !== undefined) {
        existing.category = parsed.data.category;
        existing.categorySource = "user";
        existing.categoryConfidence = 1.0;
      }
      if (parsed.data.note !== undefined || parsed.data.tags !== undefined) {
        existing.userContext = {
          note: parsed.data.note ?? existing.userContext?.note ?? "",
          tags: parsed.data.tags ?? existing.userContext?.tags ?? [],
          updatedAt: new Date(),
        };
      }
      existing.status = "completed";
      await existing.save();

      const newDelta =
        existing.direction === "credit" ? existing.amount : -existing.amount;
      const balanceDiff = newDelta - oldDelta;
      if (balanceDiff !== 0 && existing.accountId) {
        await Account.updateOne(
          { _id: existing.accountId, userId },
          {
            $inc: { manualBalance: balanceDiff },
            $set: { lastBalanceUpdatedAt: new Date() },
          }
        );
      }

      const serialized = serializeTransaction(existing);
      await aiClient.upsertRag(userId, serialized);

      return reply.code(200).send({ transaction: serialized });
    }
  );

  app.delete(
    "/:id",
    async (
      request: FastifyRequest<{ Params: { id: string } }>,
      reply: FastifyReply
    ) => {
      const { id } = request.params;
      if (!mongoose.Types.ObjectId.isValid(id)) {
        return reply.code(404).send({ error: "Transaction not found" });
      }

      const userId = request.userId!;
      const deleted = await Transaction.findOneAndDelete({ _id: id, userId });
      if (!deleted) {
        return reply.code(404).send({ error: "Transaction not found" });
      }

      if (deleted.accountId) {
        const reverseDelta =
          deleted.direction === "credit" ? -deleted.amount : deleted.amount;
        await Account.updateOne(
          { _id: deleted.accountId, userId },
          {
            $inc: { manualBalance: reverseDelta },
            $set: { lastBalanceUpdatedAt: new Date() },
          }
        );
      }

      return reply.code(200).send({ deleted: true, id });
    }
  );

  app.patch(
    "/:id/context",
    async (
      request: FastifyRequest<{ Params: { id: string } }>,
      reply: FastifyReply
    ) => {
      const parsed = patchContextBodySchema.safeParse(request.body);
      if (!parsed.success) {
        return sendValidationError(reply, parsed.error);
      }

      const { id } = request.params;
      if (!mongoose.Types.ObjectId.isValid(id)) {
        return reply.code(404).send({ error: "Transaction not found" });
      }

      const userId = request.userId!;
      const existing = await Transaction.findOne({ _id: id, userId });
      if (!existing) {
        return reply.code(404).send({ error: "Transaction not found" });
      }

      const wasNeedsContext = existing.status !== "completed";

      existing.userContext = {
        note: parsed.data.note ?? existing.userContext?.note ?? "",
        tags: parsed.data.tags ?? existing.userContext?.tags ?? [],
        updatedAt: new Date(),
      };

      if (parsed.data.category !== undefined) {
        existing.category = parsed.data.category;
        existing.categorySource = "user";
        existing.categoryConfidence = 1.0;
      }

      existing.status = "completed";
      await existing.save();

      const serialized = serializeTransaction(existing);
      await aiClient.upsertRag(userId, serialized);

      if (wasNeedsContext) {
        void maybeTriggerRetrain(userId).catch((err) => {
          console.warn("[transactions.context] Retrain trigger failed:", err);
        });
      }

      return reply.code(200).send({
        transaction: serialized,
      });
    }
  );
}
