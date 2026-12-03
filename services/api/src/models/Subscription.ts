import mongoose, { Schema, type Document, type Model } from "mongoose";

export interface ISubscription {
  userId: mongoose.Types.ObjectId;
  merchantNormalized: string;
  averageAmount: number;
  cadenceDays: number;
  nextExpectedDate: Date;
  confidence: number;
  transactionIds: mongoose.Types.ObjectId[];
  createdAt: Date;
  updatedAt: Date;
}

export interface SubscriptionDocument extends ISubscription, Document {
  _id: mongoose.Types.ObjectId;
}

const subscriptionSchema = new Schema<SubscriptionDocument>(
  {
    userId: {
      type: Schema.Types.ObjectId,
      ref: "User",
      required: true,
      index: true,
    },
    merchantNormalized: {
      type: String,
      required: true,
      trim: true,
    },
    averageAmount: {
      type: Number,
      required: true,
    },
    cadenceDays: {
      type: Number,
      required: true,
    },
    nextExpectedDate: {
      type: Date,
      required: true,
    },
    confidence: {
      type: Number,
      required: true,
    },
    transactionIds: {
      type: [Schema.Types.ObjectId],
      ref: "Transaction",
      default: [],
    },
  },
  {
    timestamps: true,
    collection: "subscriptions",
  }
);

subscriptionSchema.index(
  { userId: 1, merchantNormalized: 1 },
  { unique: true }
);

export const Subscription: Model<SubscriptionDocument> =
  mongoose.models.Subscription ??
  mongoose.model<SubscriptionDocument>("Subscription", subscriptionSchema);
