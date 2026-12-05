import mongoose, { Schema, type Document, type Model } from "mongoose";

export type InsightType =
  | "monthly_summary"
  | "anomaly_alert"
  | "pattern_change"
  | "qa";

export interface IInsight {
  userId: mongoose.Types.ObjectId;
  type: InsightType;
  title: string;
  narrative: string;
  citedTransactionIds: mongoose.Types.ObjectId[];
  period: string;
  modelName?: string;
  provider?: string;
  createdAt: Date;
}

export interface InsightDocument extends IInsight, Document {
  _id: mongoose.Types.ObjectId;
}

const insightSchema = new Schema<InsightDocument>(
  {
    userId: {
      type: Schema.Types.ObjectId,
      ref: "User",
      required: true,
      index: true,
    },
    type: {
      type: String,
      enum: ["monthly_summary", "anomaly_alert", "pattern_change", "qa"],
      required: true,
    },
    title: {
      type: String,
      required: true,
      trim: true,
    },
    narrative: {
      type: String,
      required: true,
    },
    citedTransactionIds: {
      type: [Schema.Types.ObjectId],
      ref: "Transaction",
      default: [],
    },
    period: {
      type: String,
      required: true,
      trim: true,
    },
    modelName: {
      type: String,
      default: "",
      trim: true,
    },
    provider: {
      type: String,
      default: "",
      trim: true,
    },
  },
  {
    timestamps: { createdAt: true, updatedAt: false },
    collection: "insights",
  }
);

insightSchema.index({ userId: 1, createdAt: -1 });

export const Insight: Model<InsightDocument> =
  mongoose.models.Insight ??
  mongoose.model<InsightDocument>("Insight", insightSchema);
