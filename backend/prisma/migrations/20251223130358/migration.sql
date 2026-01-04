-- CreateEnum
CREATE TYPE "PositionStatus" AS ENUM ('OPEN', 'CLOSED', 'LIQUIDATED');

-- CreateEnum
CREATE TYPE "ChainEventType" AS ENUM ('POSITION_OPENED', 'POSITION_CLOSED', 'POSITION_LIQUIDATED', 'DEPOSIT', 'WITHDRAW', 'FUNDING_PAID', 'PRICE_UPDATED', 'CONFIG_UPDATED', 'PAUSE');

-- CreateTable
CREATE TABLE "User" (
    "id" TEXT NOT NULL,
    "address" TEXT NOT NULL,
    "apiKey" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "User_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "Market" (
    "id" INTEGER NOT NULL,
    "symbol" TEXT NOT NULL,
    "baseAsset" TEXT NOT NULL,
    "quoteAsset" TEXT NOT NULL,
    "maxLeverage" BIGINT NOT NULL,
    "initMr" BIGINT NOT NULL,
    "maintMr" BIGINT NOT NULL,
    "feeRate" BIGINT NOT NULL,
    "liqRewardRate" BIGINT NOT NULL,
    "settlementTokenId" INTEGER NOT NULL,
    "isActive" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Market_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "PriceFeed" (
    "id" TEXT NOT NULL,
    "marketId" INTEGER NOT NULL,
    "price" BIGINT NOT NULL,
    "source" TEXT NOT NULL,
    "signature" TEXT,
    "timestamp" TIMESTAMP(3) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "PriceFeed_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "Position" (
    "id" TEXT NOT NULL,
    "chainId" BIGINT NOT NULL,
    "userAddr" TEXT NOT NULL,
    "marketId" INTEGER NOT NULL,
    "isLong" BOOLEAN NOT NULL,
    "margin" BIGINT NOT NULL,
    "leverage" BIGINT NOT NULL,
    "notional" BIGINT NOT NULL,
    "entryPrice" BIGINT NOT NULL,
    "feesPaid" BIGINT NOT NULL DEFAULT 0,
    "fundingPaid" BIGINT NOT NULL DEFAULT 0,
    "status" "PositionStatus" NOT NULL DEFAULT 'OPEN',
    "healthFactor" DECIMAL(18,8),
    "openedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "closedAt" TIMESTAMP(3),
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Position_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "LiquidationLog" (
    "id" TEXT NOT NULL,
    "positionId" TEXT NOT NULL,
    "marketId" INTEGER NOT NULL,
    "traderAddr" TEXT NOT NULL,
    "liquidatorAddr" TEXT NOT NULL,
    "liquidationPrice" BIGINT NOT NULL,
    "rewardToLiquidator" BIGINT NOT NULL,
    "valueToVault" BIGINT NOT NULL,
    "txHash" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "LiquidationLog_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ChainEventCursor" (
    "id" TEXT NOT NULL DEFAULT 'main',
    "lastBlock" BIGINT NOT NULL DEFAULT 0,
    "lastTxVersion" BIGINT NOT NULL DEFAULT 0,
    "lastEventIndex" INTEGER NOT NULL DEFAULT 0,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "ChainEventCursor_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "FailedEvent" (
    "id" TEXT NOT NULL,
    "txVersion" BIGINT NOT NULL,
    "eventIndex" INTEGER NOT NULL,
    "eventType" TEXT NOT NULL,
    "eventData" JSONB NOT NULL,
    "errorMessage" TEXT NOT NULL,
    "retryCount" INTEGER NOT NULL DEFAULT 0,
    "maxRetries" INTEGER NOT NULL DEFAULT 3,
    "isSkipped" BOOLEAN NOT NULL DEFAULT false,
    "lastRetryAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "FailedEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ChainEvent" (
    "id" TEXT NOT NULL,
    "type" "ChainEventType" NOT NULL,
    "txHash" TEXT NOT NULL,
    "txVersion" BIGINT NOT NULL,
    "blockHeight" BIGINT NOT NULL,
    "data" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ChainEvent_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "User_address_key" ON "User"("address");

-- CreateIndex
CREATE UNIQUE INDEX "User_apiKey_key" ON "User"("apiKey");

-- CreateIndex
CREATE UNIQUE INDEX "Market_symbol_key" ON "Market"("symbol");

-- CreateIndex
CREATE INDEX "PriceFeed_marketId_timestamp_idx" ON "PriceFeed"("marketId", "timestamp");

-- CreateIndex
CREATE UNIQUE INDEX "Position_chainId_key" ON "Position"("chainId");

-- CreateIndex
CREATE INDEX "Position_userAddr_status_idx" ON "Position"("userAddr", "status");

-- CreateIndex
CREATE INDEX "Position_marketId_status_idx" ON "Position"("marketId", "status");

-- CreateIndex
CREATE INDEX "LiquidationLog_traderAddr_idx" ON "LiquidationLog"("traderAddr");

-- CreateIndex
CREATE INDEX "LiquidationLog_liquidatorAddr_idx" ON "LiquidationLog"("liquidatorAddr");

-- CreateIndex
CREATE INDEX "FailedEvent_isSkipped_retryCount_idx" ON "FailedEvent"("isSkipped", "retryCount");

-- CreateIndex
CREATE UNIQUE INDEX "FailedEvent_txVersion_eventIndex_key" ON "FailedEvent"("txVersion", "eventIndex");

-- CreateIndex
CREATE INDEX "ChainEvent_type_createdAt_idx" ON "ChainEvent"("type", "createdAt");

-- CreateIndex
CREATE INDEX "ChainEvent_txVersion_idx" ON "ChainEvent"("txVersion");

-- AddForeignKey
ALTER TABLE "PriceFeed" ADD CONSTRAINT "PriceFeed_marketId_fkey" FOREIGN KEY ("marketId") REFERENCES "Market"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Position" ADD CONSTRAINT "Position_userAddr_fkey" FOREIGN KEY ("userAddr") REFERENCES "User"("address") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Position" ADD CONSTRAINT "Position_marketId_fkey" FOREIGN KEY ("marketId") REFERENCES "Market"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "LiquidationLog" ADD CONSTRAINT "LiquidationLog_positionId_fkey" FOREIGN KEY ("positionId") REFERENCES "Position"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "LiquidationLog" ADD CONSTRAINT "LiquidationLog_marketId_fkey" FOREIGN KEY ("marketId") REFERENCES "Market"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
