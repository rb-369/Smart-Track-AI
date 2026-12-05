import mongoose, { Schema, type Document, type Model } from "mongoose";

export interface RefreshTokenEntry {
  tokenHash: string;
  expiresAt: Date;
}

export interface IUser {
  email: string;
  passwordHash: string;
  name: string;
  currency: string;
  monthlyBudget: number;
  refreshTokens: RefreshTokenEntry[];
  createdAt: Date;
  updatedAt: Date;
}

export interface UserDocument extends IUser, Document {
  _id: mongoose.Types.ObjectId;
}

const refreshTokenSchema = new Schema<RefreshTokenEntry>(
  {
    tokenHash: { type: String, required: true },
    expiresAt: { type: Date, required: true },
  },
  { _id: false }
);

const userSchema = new Schema<UserDocument>(
  {
    email: {
      type: String,
      required: true,
      unique: true,
      lowercase: true,
      trim: true,
      index: true,
    },
    passwordHash: {
      type: String,
      required: true,
    },
    name: {
      type: String,
      required: true,
      trim: true,
    },
    currency: {
      type: String,
      default: "INR",
      trim: true,
    },
    monthlyBudget: {
      type: Number,
      default: 0,
      min: 0,
    },
    refreshTokens: {
      type: [refreshTokenSchema],
      default: [],
    },
  },
  {
    timestamps: true,
    collection: "users",
  }
);

export const User: Model<UserDocument> =
  mongoose.models.User ?? mongoose.model<UserDocument>("User", userSchema);
