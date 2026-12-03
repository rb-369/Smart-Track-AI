import { buildApp } from "./app.js";
import { config } from "./config.js";
import { connectDb } from "./db.js";

async function start(): Promise<void> {
  const app = buildApp();
  try {
    await connectDb(config.MONGO_URI);
    await app.listen({ port: config.PORT, host: config.HOST });
  } catch (err) {
    app.log.error(err);
    process.exit(1);
  }
}

void start();
