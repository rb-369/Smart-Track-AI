import Fastify, { type FastifyInstance } from "fastify";
import { accountRoutes } from "./routes/accounts.js";
import { authRoutes } from "./routes/auth.js";

export function buildApp(): FastifyInstance {
  const app = Fastify({
    logger: process.env.NODE_ENV !== "test",
  });

  app.get("/health", async () => {
    return { status: "ok", service: "api" };
  });

  app.register(authRoutes, { prefix: "/api/auth" });
  app.register(accountRoutes, { prefix: "/api/accounts" });

  return app;
}
