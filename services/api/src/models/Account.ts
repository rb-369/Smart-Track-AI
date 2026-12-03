import mongoose, { Schema, type Document, type Model } from "mongoose";

export interface IAccount {
  userId: mongoose.Types.ObjectId;
  bankName: string;
  accountLast4: string;
  manualBalance: number;
  lastBalanceUpdatedAt: Date;
  createdAt: Date;
  updatedAt: Date;
}

export interface AccountDocument extends IAccount, Document {
  _id: mongoose.Types.ObjectId;
}

const accountSchema = new Schema<AccountDocument>(
  {
    userId: {
      type: Schema.Types.ObjectId,
      ref: "User",
      required: true,
      index: true,
    },
    bankName: {
      type: String,
      required: true,
      trim: true,
    },
    accountLast4: {
      type: String,
      required: true,
      trim: true,
    },
    manualBalance: {
      type: Number,
      default: 0,
    },
    lastBalanceUpdatedAt: {
      type: Date,
      default: Date.now,
    },
  },
  {
    timestamps: true,
    collection: "accounts",
  }
);

accountSchema.index(
  { userId: 1, bankName: 1, accountLast4: 1 },
  { unique: true }
);

export const Account: Model<AccountDocument> =
  mongoose.models.Account ?? mongoose.model<AccountDocument>("Account", accountSchema);
