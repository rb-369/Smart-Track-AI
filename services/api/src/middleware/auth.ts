import type { FastifyReply, FastifyRequest } from "fastify";
import jwt from "jsonwebtoken";
import { config } from "../config.js";

declare module "fastify" {
  interface FastifyRequest {
    userId?: string;
  }
}

export interface AccessTokenPayload {
  sub: string;
  type: "access";
  iat?: number;
  exp?: number;
}

/**
 * Fastify preHandler hook that validates the Bearer JWT access token
 * and attaches `request.userId`.
 */
export async function authMiddleware(
  request: FastifyRequest,
  reply: FastifyReply
): Promise<void> {
  const authHeader = request.headers.authorization;
  if (!authHeader || !authHeader.startsWith("Bearer ")) {
    await reply.code(401).send({ error: "Unauthorized" });
    return;
  }

  const token = authHeader.slice("Bearer ".length).trim();
  if (!token) {
    await reply.code(401).send({ error: "Unauthorized" });
    return;
  }

  try {
    const decoded = jwt.verify(token, config.JWT_ACCESS_SECRET) as AccessTokenPayload;
    if (decoded.type !== "access" || typeof decoded.sub !== "string" || !decoded.sub) {
      await reply.code(401).send({ error: "Unauthorized" });
      return;
    }
    request.userId = decoded.sub;
  } catch {
    await reply.code(401).send({ error: "Unauthorized" });
  }
}
