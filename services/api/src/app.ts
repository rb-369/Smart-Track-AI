import Fastify, { type FastifyInstance } from "fastify";
import cors from "@fastify/cors";
import { config } from "./config.js";
import { accountRoutes } from "./routes/accounts.js";
import { analyticsRoutes } from "./routes/analytics.js";
import { authRoutes } from "./routes/auth.js";
import { insightRoutes } from "./routes/insights.js";
import { transactionRoutes } from "./routes/transactions.js";

export function buildApp(): FastifyInstance {
  const app = Fastify({
    logger: process.env.NODE_ENV !== "test",
  });

  app.register(cors, {
    origin: config.CORS_ORIGIN.split(",").map((o) => o.trim()),
    credentials: true,
    methods: ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
  });

  app.get("/health", async () => {
    return { status: "ok", service: "api" };
  });

  app.register(authRoutes, { prefix: "/api/auth" });
  app.register(accountRoutes, { prefix: "/api/accounts" });
  app.register(transactionRoutes, { prefix: "/api/transactions" });
  app.register(analyticsRoutes, { prefix: "/api" });
  app.register(insightRoutes, { prefix: "/api/insights" });

  return app;
}
