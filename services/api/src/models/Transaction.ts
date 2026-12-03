import mongoose, { Schema, type Document, type Model } from "mongoose";

export type TransactionDirection = "debit" | "credit";
export type TransactionSource = "bank_sms" | "manual";
export type CategorySource = "rule" | "ml" | "llm" | "user";
export type TransactionStatus = "needs_context" | "completed";

export interface IUserContext {
  note: string;
  tags: string[];
  updatedAt: Date;
}

export interface ITransaction {
  userId: mongoose.Types.ObjectId;
  accountId: mongoose.Types.ObjectId | null;
  direction: TransactionDirection;
  amount: number;
  currency: string;
  merchantRaw: string;
  merchantNormalized: string;
  refId: string | null;
  dedupeKey: string;
  occurredAt: Date;
  source: TransactionSource;
  rawSmsMasked: string;
  rawSmsBalance: number | null;
  category: string;
  categorySource: CategorySource;
  categoryConfidence: number;
  status: TransactionStatus;
  userContext: IUserContext;
  isAnomaly: boolean;
  anomalyReason: string | null;
  createdAt: Date;
  updatedAt: Date;
}

export interface TransactionDocument extends ITransaction, Document {
  _id: mongoose.Types.ObjectId;
}

const userContextSchema = new Schema<IUserContext>(
  {
    note: { type: String, default: "" },
    tags: { type: [String], default: [] },
    updatedAt: { type: Date, default: Date.now },
  },
  { _id: false }
);

const transactionSchema = new Schema<TransactionDocument>(
  {
    userId: {
      type: Schema.Types.ObjectId,
      ref: "User",
      required: true,
      index: true,
    },
    accountId: {
      type: Schema.Types.ObjectId,
      ref: "Account",
      default: null,
    },
    direction: {
      type: String,
      enum: ["debit", "credit"],
      required: true,
    },
    amount: {
      type: Number,
      required: true,
    },
    currency: {
      type: String,
      default: "INR",
      trim: true,
    },
    merchantRaw: {
      type: String,
      required: true,
      trim: true,
    },
    merchantNormalized: {
      type: String,
      default: "",
      trim: true,
    },
    refId: {
      type: String,
      default: null,
      trim: true,
    },
    dedupeKey: {
      type: String,
      required: true,
    },
    occurredAt: {
      type: Date,
      required: true,
      index: true,
    },
    source: {
      type: String,
      enum: ["bank_sms", "manual"],
      default: "bank_sms",
    },
    rawSmsMasked: {
      type: String,
      default: "",
    },
    rawSmsBalance: {
      type: Number,
      default: null,
    },
    category: {
      type: String,
      default: "Uncategorized",
      trim: true,
    },
    categorySource: {
      type: String,
      enum: ["rule", "ml", "llm", "user"],
      default: "rule",
    },
    categoryConfidence: {
      type: Number,
      default: 0,
    },
    status: {
      type: String,
      enum: ["needs_context", "completed"],
      default: "needs_context",
    },
    userContext: {
      type: userContextSchema,
      default: () => ({ note: "", tags: [], updatedAt: new Date() }),
    },
    isAnomaly: {
      type: Boolean,
      default: false,
    },
    anomalyReason: {
      type: String,
      default: null,
    },
  },
  {
    timestamps: true,
    collection: "transactions",
  }
);

transactionSchema.index({ userId: 1, dedupeKey: 1 }, { unique: true });

export const Transaction: Model<TransactionDocument> =
  mongoose.models.Transaction ??
  mongoose.model<TransactionDocument>("Transaction", transactionSchema);
