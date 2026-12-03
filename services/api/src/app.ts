import Fastify, { type FastifyInstance } from "fastify";
import { authRoutes } from "./routes/auth.js";

export function buildApp(): FastifyInstance {
  const app = Fastify({
    logger: process.env.NODE_ENV !== "test",
  });

  app.get("/health", async () => {
    return { status: "ok", service: "api" };
  });

  app.register(authRoutes, { prefix: "/api/auth" });

  return app;
}
