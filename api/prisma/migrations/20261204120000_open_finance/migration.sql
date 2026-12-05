-- CreateEnum
CREATE TYPE "SuggestionSource" AS ENUM ('NOTIFICATION', 'OPEN_FINANCE');

-- CreateEnum
CREATE TYPE "SuggestionMatchKind" AS ENUM ('TRANSACTION', 'FORECAST', 'INVOICE', 'SUGGESTION');

-- AlterEnum
ALTER TYPE "SuggestionStatus" ADD VALUE 'DUPLICATE';

-- AlterTable
ALTER TABLE "Suggestion" ADD COLUMN "source" "SuggestionSource" NOT NULL DEFAULT 'NOTIFICATION',
ADD COLUMN "externalId" TEXT,
ADD COLUMN "ofAccountId" TEXT,
ADD COLUMN "raw" JSONB,
ADD COLUMN "matchKind" "SuggestionMatchKind",
ADD COLUMN "matchId" TEXT,
ADD COLUMN "matchReason" TEXT,
ADD COLUMN "matchConfidence" DOUBLE PRECISION,
ADD COLUMN "undoData" JSONB;

-- CreateIndex
CREATE INDEX "Suggestion_userId_externalId_idx" ON "Suggestion"("userId", "externalId");

-- CreateTable
CREATE TABLE "OpenFinanceItem" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "itemId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "status" TEXT,
    "lastSyncAt" TIMESTAMP(3),
    "lastError" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "OpenFinanceItem_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "OpenFinanceAccount" (
    "id" TEXT NOT NULL,
    "itemId" TEXT NOT NULL,
    "pluggyId" TEXT NOT NULL,
    "type" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "number" TEXT,
    "accountId" TEXT,
    "cardId" TEXT,
    "syncFrom" DATE NOT NULL,
    "lastSyncAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "OpenFinanceAccount_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "OpenFinanceItem_userId_itemId_key" ON "OpenFinanceItem"("userId", "itemId");

-- CreateIndex
CREATE UNIQUE INDEX "OpenFinanceAccount_pluggyId_key" ON "OpenFinanceAccount"("pluggyId");

-- AddForeignKey
ALTER TABLE "OpenFinanceItem" ADD CONSTRAINT "OpenFinanceItem_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "OpenFinanceAccount" ADD CONSTRAINT "OpenFinanceAccount_itemId_fkey" FOREIGN KEY ("itemId") REFERENCES "OpenFinanceItem"("id") ON DELETE CASCADE ON UPDATE CASCADE;
