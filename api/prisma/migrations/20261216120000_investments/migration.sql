-- CreateTable
CREATE TABLE "Investment" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "itemId" TEXT NOT NULL,
    "pluggyId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "code" TEXT,
    "type" TEXT NOT NULL,
    "subtype" TEXT,
    "issuer" TEXT,
    "quantity" DOUBLE PRECISION,
    "unitValue" DOUBLE PRECISION,
    "amount" INTEGER,
    "balance" INTEGER,
    "invested" INTEGER,
    "withdrawable" INTEGER,
    "refDate" DATE,
    "dueDate" DATE,
    "rate" DOUBLE PRECISION,
    "rateType" TEXT,
    "fixedAnnualRate" DOUBLE PRECISION,
    "status" TEXT,
    "closed" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Investment_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "Investment_pluggyId_key" ON "Investment"("pluggyId");

-- CreateIndex
CREATE INDEX "Investment_userId_closed_idx" ON "Investment"("userId", "closed");

-- CreateIndex
CREATE INDEX "Investment_itemId_idx" ON "Investment"("itemId");

-- AddForeignKey
ALTER TABLE "Investment" ADD CONSTRAINT "Investment_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Investment" ADD CONSTRAINT "Investment_itemId_fkey" FOREIGN KEY ("itemId") REFERENCES "OpenFinanceItem"("id") ON DELETE CASCADE ON UPDATE CASCADE;
