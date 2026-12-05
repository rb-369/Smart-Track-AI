import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import mongoose from "mongoose";
import { z } from "zod";
import { authMiddleware } from "../middleware/auth.js";
import { Account, type AccountDocument } from "../models/Account.js";

const createAccountSchema = z.object({
  bankName: z.string().trim().min(1),
  accountLast4: z.string().trim().min(1),
  manualBalance: z.number().finite().optional(),
});

const updateBalanceSchema = z.object({
  manualBalance: z.number().finite(),
});

function serializeAccount(account: AccountDocument) {
  return {
    id: account._id.toString(),
    userId: account.userId.toString(),
    bankName: account.bankName,
    accountLast4: account.accountLast4,
    manualBalance: account.manualBalance,
    lastBalanceUpdatedAt: account.lastBalanceUpdatedAt,
    createdAt: account.createdAt,
    updatedAt: account.updatedAt,
  };
}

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

/**
 * Register bank account routes under `/api/accounts`.
 */
export async function accountRoutes(app: FastifyInstance): Promise<void> {
  app.addHook("preHandler", authMiddleware);

  app.get("/", async (request: FastifyRequest, reply: FastifyReply) => {
    const accounts = await Account.find({ userId: request.userId }).sort({
      createdAt: 1,
    });
    return reply.code(200).send({
      accounts: accounts.map(serializeAccount),
    });
  });

  app.post("/", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = createAccountSchema.safeParse(request.body);
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    const { bankName, accountLast4, manualBalance } = parsed.data;
    const existing = await Account.findOne({
      userId: request.userId,
      bankName,
      accountLast4,
    }).lean();
    if (existing) {
      return reply.code(409).send({ error: "Account already exists" });
    }

    const account = new Account({
      userId: request.userId,
      bankName,
      accountLast4,
      manualBalance: manualBalance ?? 0,
      lastBalanceUpdatedAt: new Date(),
    });

    try {
      await account.save();
    } catch (err) {
      if (isDuplicateKeyError(err)) {
        return reply.code(409).send({ error: "Account already exists" });
      }
      throw err;
    }

    return reply.code(201).send({
      account: serializeAccount(account),
    });
  });

  app.patch(
    "/:id/balance",
    async (
      request: FastifyRequest<{ Params: { id: string } }>,
      reply: FastifyReply
    ) => {
      const parsed = updateBalanceSchema.safeParse(request.body);
      if (!parsed.success) {
        return sendValidationError(reply, parsed.error);
      }

      const { id } = request.params;
      if (!mongoose.Types.ObjectId.isValid(id)) {
        return reply.code(404).send({ error: "Account not found" });
      }

      const account = await Account.findOneAndUpdate(
        { _id: id, userId: request.userId },
        {
          $set: {
            manualBalance: parsed.data.manualBalance,
            lastBalanceUpdatedAt: new Date(),
          },
        },
        { returnDocument: "after" }
      );

      if (!account) {
        return reply.code(404).send({ error: "Account not found" });
      }

      return reply.code(200).send({
        account: serializeAccount(account),
      });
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
        return reply.code(404).send({ error: "Account not found" });
      }

      const deleted = await Account.findOneAndDelete({
        _id: id,
        userId: request.userId,
      });
      if (!deleted) {
        return reply.code(404).send({ error: "Account not found" });
      }

      return reply.code(200).send({ deleted: true, id });
    }
  );
}
