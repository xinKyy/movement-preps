-- RenameColumn: valueToVault -> valueToTrader (保留数据)
ALTER TABLE "LiquidationLog" RENAME COLUMN "valueToVault" TO "valueToTrader";
