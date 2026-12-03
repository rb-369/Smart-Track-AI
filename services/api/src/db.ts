import mongoose from "mongoose";
import { config } from "./config.js";

/**
 * Connect to MongoDB using the configured URI.
 */
export async function connectDb(uri: string = config.MONGO_URI): Promise<typeof mongoose> {
  if (mongoose.connection.readyState === 1) {
    return mongoose;
  }
  return mongoose.connect(uri);
}

/**
 * Disconnect from MongoDB if currently connected.
 */
export async function disconnectDb(): Promise<void> {
  if (mongoose.connection.readyState !== 0) {
    await mongoose.disconnect();
  }
}
