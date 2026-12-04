import { z } from "zod";

const envSchema = z.object({
  NODE_ENV: z.enum(["development", "test", "production"]).default("development"),
  PORT: z.coerce.number().int().positive().default(4000),
  HOST: z.string().min(1).default("0.0.0.0"),
  CORS_ORIGIN: z.string().default("http://localhost:3000"),
  MONGO_URI: z.string().min(1).default("mongodb://localhost:27017/smart_track_ai"),
  JWT_ACCESS_SECRET: z.string().min(1).default("dev-access-secret-change-in-prod"),
  JWT_REFRESH_SECRET: z.string().min(1).default("dev-refresh-secret-change-in-prod"),
  INTERNAL_API_SECRET: z.string().min(1).default("dev-internal-secret-change-in-prod"),
  AI_SERVICE_URL: z.string().url().default("http://127.0.0.1:8000"),
});

export type AppConfig = z.infer<typeof envSchema>;

/**
 * Parse and validate runtime environment configuration.
 */
export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  return envSchema.parse(env);
}

export const config: AppConfig = loadConfig();
