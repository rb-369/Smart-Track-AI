import { createHash, randomUUID } from "node:crypto";
import bcrypt from "bcryptjs";
import type { FastifyInstance, FastifyReply, FastifyRequest } from "fastify";
import jwt from "jsonwebtoken";
import { z } from "zod";
import { config } from "../config.js";
import { authMiddleware, type AccessTokenPayload } from "../middleware/auth.js";
import { User, type UserDocument } from "../models/User.js";

const registerSchema = z.object({
  email: z.string().trim().email(),
  password: z.string().min(6),
  name: z.string().trim().min(1),
  currency: z.string().trim().min(1).optional(),
});

const loginSchema = z.object({
  email: z.string().trim().email(),
  password: z.string().min(1),
});

const refreshSchema = z.object({
  refreshToken: z.string().min(1),
});

const logoutSchema = z.object({
  refreshToken: z.string().min(1).optional(),
});

const updateMeSchema = z.object({
  name: z.string().trim().min(1).optional(),
  currency: z.string().trim().min(1).optional(),
  monthlyBudget: z.number().finite().min(0).optional(),
});

interface RefreshTokenPayload {
  sub: string;
  type: "refresh";
  jti?: string;
  iat?: number;
  exp?: number;
}

const REFRESH_TTL_MS = 7 * 24 * 60 * 60 * 1000;

function hashToken(token: string): string {
  return createHash("sha256").update(token).digest("hex");
}

function issueTokens(userId: string): {
  accessToken: string;
  refreshToken: string;
  refreshExpiresAt: Date;
} {
  const accessToken = jwt.sign(
    { sub: userId, type: "access" },
    config.JWT_ACCESS_SECRET,
    { expiresIn: "15m" }
  );
  const refreshToken = jwt.sign(
    { sub: userId, type: "refresh", jti: randomUUID() },
    config.JWT_REFRESH_SECRET,
    { expiresIn: "7d" }
  );
  const refreshExpiresAt = new Date(Date.now() + REFRESH_TTL_MS);
  return { accessToken, refreshToken, refreshExpiresAt };
}

function serializeUser(user: UserDocument) {
  return {
    id: user._id.toString(),
    email: user.email,
    name: user.name,
    currency: user.currency,
    monthlyBudget: user.monthlyBudget ?? 0,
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
 * Register authentication routes under `/api/auth`.
 */
export async function authRoutes(app: FastifyInstance): Promise<void> {
  app.post("/register", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = registerSchema.safeParse(request.body);
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    const email = parsed.data.email.toLowerCase();
    const existing = await User.findOne({ email }).lean();
    if (existing) {
      return reply.code(409).send({ error: "Email already registered" });
    }

    const passwordHash = await bcrypt.hash(parsed.data.password, 10);
    const user = new User({
      email,
      passwordHash,
      name: parsed.data.name,
      currency: parsed.data.currency ?? "INR",
    });

    const { accessToken, refreshToken, refreshExpiresAt } = issueTokens(
      user._id.toString()
    );
    user.refreshTokens.push({
      tokenHash: hashToken(refreshToken),
      expiresAt: refreshExpiresAt,
    });

    try {
      await user.save();
    } catch (err) {
      if (isDuplicateKeyError(err)) {
        return reply.code(409).send({ error: "Email already registered" });
      }
      throw err;
    }

    return reply.code(201).send({
      user: serializeUser(user),
      accessToken,
      refreshToken,
    });
  });

  app.post("/login", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = loginSchema.safeParse(request.body);
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    const email = parsed.data.email.toLowerCase();
    const user = await User.findOne({ email });
    if (!user) {
      return reply.code(401).send({ error: "Invalid email or password" });
    }

    const passwordValid = await bcrypt.compare(
      parsed.data.password,
      user.passwordHash
    );
    if (!passwordValid) {
      return reply.code(401).send({ error: "Invalid email or password" });
    }

    const now = new Date();
    user.refreshTokens = user.refreshTokens.filter((entry) => entry.expiresAt > now);

    const { accessToken, refreshToken, refreshExpiresAt } = issueTokens(
      user._id.toString()
    );
    user.refreshTokens.push({
      tokenHash: hashToken(refreshToken),
      expiresAt: refreshExpiresAt,
    });
    await user.save();

    return reply.code(200).send({
      user: serializeUser(user),
      accessToken,
      refreshToken,
    });
  });

  app.post("/refresh", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = refreshSchema.safeParse(request.body);
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    let decoded: RefreshTokenPayload;
    try {
      decoded = jwt.verify(
        parsed.data.refreshToken,
        config.JWT_REFRESH_SECRET
      ) as RefreshTokenPayload;
    } catch {
      return reply.code(401).send({ error: "Invalid refresh token" });
    }

    if (decoded.type !== "refresh" || typeof decoded.sub !== "string" || !decoded.sub) {
      return reply.code(401).send({ error: "Invalid refresh token" });
    }

    const user = await User.findById(decoded.sub);
    if (!user) {
      return reply.code(401).send({ error: "Invalid refresh token" });
    }

    const incomingHash = hashToken(parsed.data.refreshToken);
    const now = new Date();
    const matchingEntry = user.refreshTokens.find(
      (entry) => entry.tokenHash === incomingHash && entry.expiresAt > now
    );

    if (!matchingEntry) {
      return reply.code(401).send({ error: "Invalid or expired refresh token" });
    }

    // Rotate: drop the used token and any expired tokens, then store the new one
    user.refreshTokens = user.refreshTokens.filter(
      (entry) => entry.tokenHash !== incomingHash && entry.expiresAt > now
    );

    const { accessToken, refreshToken, refreshExpiresAt } = issueTokens(
      user._id.toString()
    );
    user.refreshTokens.push({
      tokenHash: hashToken(refreshToken),
      expiresAt: refreshExpiresAt,
    });
    await user.save();

    return reply.code(200).send({
      accessToken,
      refreshToken,
    });
  });

  app.post("/logout", async (request: FastifyRequest, reply: FastifyReply) => {
    const parsed = logoutSchema.safeParse(request.body ?? {});
    if (!parsed.success) {
      return sendValidationError(reply, parsed.error);
    }

    if (parsed.data.refreshToken) {
      const tokenHash = hashToken(parsed.data.refreshToken);
      await User.updateOne(
        { "refreshTokens.tokenHash": tokenHash },
        { $pull: { refreshTokens: { tokenHash } } }
      );
      return reply.code(200).send({ ok: true });
    }

    const authHeader = request.headers.authorization;
    if (authHeader?.startsWith("Bearer ")) {
      const token = authHeader.slice("Bearer ".length).trim();
      try {
        const decoded = jwt.verify(
          token,
          config.JWT_ACCESS_SECRET
        ) as AccessTokenPayload;
        if (decoded.type === "access" && typeof decoded.sub === "string" && decoded.sub) {
          await User.updateOne(
            { _id: decoded.sub },
            { $set: { refreshTokens: [] } }
          );
          return reply.code(200).send({ ok: true });
        }
      } catch {
        return reply.code(401).send({ error: "Unauthorized" });
      }
    }

    return reply.code(400).send({ error: "refreshToken is required" });
  });

  app.get(
    "/me",
    { preHandler: [authMiddleware] },
    async (request: FastifyRequest, reply: FastifyReply) => {
      const user = await User.findById(request.userId);
      if (!user) {
        return reply.code(404).send({ error: "User not found" });
      }

      return reply.code(200).send({
        user: serializeUser(user),
      });
    }
  );

  app.patch(
    "/me",
    { preHandler: [authMiddleware] },
    async (request: FastifyRequest, reply: FastifyReply) => {
      const parsed = updateMeSchema.safeParse(request.body);
      if (!parsed.success) {
        return sendValidationError(reply, parsed.error);
      }

      const updates: Record<string, unknown> = {};
      if (parsed.data.name !== undefined) updates.name = parsed.data.name;
      if (parsed.data.currency !== undefined) updates.currency = parsed.data.currency;
      if (parsed.data.monthlyBudget !== undefined) {
        updates.monthlyBudget = parsed.data.monthlyBudget;
      }

      const user = await User.findByIdAndUpdate(
        request.userId,
        { $set: updates },
        { returnDocument: "after" }
      );
      if (!user) {
        return reply.code(404).send({ error: "User not found" });
      }

      return reply.code(200).send({
        user: serializeUser(user),
      });
    }
  );
}
