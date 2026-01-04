/**
 * 清算器服务
 * 监控持仓健康度，触发清算
 */
import { config } from '../config';
import { liquidatorLogger as logger } from '../lib/logger';
import prisma from '../db/client';
import {
  getLiquidatorAccount,
  liquidate as chainLiquidate,
  getOraclePrice,
  fromFixedPoint,
} from '../lib/chain';

// ========== 健康度计算 ==========

interface PositionHealth {
  positionId: string;
  chainId: bigint;
  userAddr: string;
  marketId: number;
  isLong: boolean;
  margin: bigint;
  notional: bigint;
  entryPrice: bigint;
  feesPaid: bigint;
  fundingPaid: bigint;
  maintMr: bigint;
  currentPrice: bigint;
  equity: bigint;
  marginRatio: number;
  healthFactor: number;
  isLiquidatable: boolean;
}

/**
 * 计算持仓健康度
 */
function calculateHealth(
  position: {
    id: string;
    chainId: bigint;
    userAddr: string;
    marketId: number;
    isLong: boolean;
    margin: bigint;
    notional: bigint;
    entryPrice: bigint;
    feesPaid: bigint;
    fundingPaid: bigint;
    market: { maintMr: bigint };
  },
  currentPrice: bigint
): PositionHealth {
  const { margin, notional, entryPrice, isLong, feesPaid, fundingPaid } = position;
  const maintMr = position.market.maintMr;

  // PnL 计算
  let pnl: bigint;
  if (isLong) {
    pnl = ((currentPrice - entryPrice) * notional) / entryPrice;
  } else {
    pnl = ((entryPrice - currentPrice) * notional) / entryPrice;
  }

  // Equity = margin + pnl - fees - funding
  let equity = margin + pnl - feesPaid - fundingPaid;
  if (equity < 0n) equity = 0n;

  // Margin Ratio = equity / notional
  const marginRatio = Number((equity * config.PRECISION) / notional) / Number(config.PRECISION);

  // Health Factor = marginRatio / maintMr
  const maintMrNum = Number(maintMr) / Number(config.PRECISION);
  const healthFactor = marginRatio / maintMrNum;

  // 可清算条件: healthFactor < 1 (即 marginRatio < maintMr)
  const isLiquidatable = healthFactor < 1;

  return {
    positionId: position.id,
    chainId: position.chainId,
    userAddr: position.userAddr,
    marketId: position.marketId,
    isLong,
    margin,
    notional,
    entryPrice,
    feesPaid,
    fundingPaid,
    maintMr,
    currentPrice,
    equity,
    marginRatio,
    healthFactor,
    isLiquidatable,
  };
}

// ========== 清算执行 ==========

/**
 * 执行清算
 */
async function executeLiquidation(
  positionHealth: PositionHealth,
  liquidatorAccount: NonNullable<ReturnType<typeof getLiquidatorAccount>>
): Promise<boolean> {
  const { positionId, chainId, userAddr, marketId } = positionHealth;

  logger.info(
    {
      positionId,
      userAddr,
      marketId,
      healthFactor: positionHealth.healthFactor.toFixed(4),
    },
    'Executing liquidation'
  );

  try {
    // 解码 chainId 获取链上 position_id
    const chainPositionId = chainId & 0xFFFFFFFFn;

    // 调用链上清算
    const txResult = await chainLiquidate(
      liquidatorAccount,
      liquidatorAccount.accountAddress.toString(),
      userAddr,
      marketId,
      chainPositionId,
      config.MODULE_ADDRESS
    );

    logger.info(
      {
        positionId,
        txHash: txResult.hash,
        success: txResult.success,
      },
      'Liquidation transaction submitted'
    );

    if (txResult.success) {
      // 更新数据库状态（标记为清算中，等待事件监听器确认）
      // 不在此处创建 liquidationLog，由事件监听器统一处理，避免重复记录
      await prisma.position.update({
        where: { id: positionId },
        data: {
          status: 'LIQUIDATED',
          closedAt: new Date(),
        },
      });

      // 清算日志将由事件监听器在收到 PositionLiquidated 事件时创建
      // 那时才能获取到完整的 reward_to_liquidator 和 value_to_vault 数据

      logger.info({ positionId, txHash: txResult.hash }, 'Liquidation successful, awaiting event confirmation');
      return true;
    } else {
      logger.error({ positionId, txHash: txResult.hash }, 'Liquidation transaction failed');
      return false;
    }
  } catch (error) {
    logger.error({ error, positionId }, 'Liquidation execution failed');
    return false;
  }
}

// ========== 主循环 ==========

/**
 * 执行一次清算检查
 */
export async function runLiquidationCheck(): Promise<number> {
  logger.debug('Starting liquidation check cycle');

  const liquidatorAccount = getLiquidatorAccount();
  if (!liquidatorAccount) {
    logger.warn('No liquidator account configured');
    return 0;
  }

  // 获取所有活跃市场
  const markets = await prisma.market.findMany({
    where: { isActive: true },
  });

  if (markets.length === 0) {
    logger.debug('No active markets');
    return 0;
  }

  // 获取每个市场的最新价格
  const priceMap = new Map<number, bigint>();
  for (const market of markets) {
    const latestPrice = await prisma.priceFeed.findFirst({
      where: { marketId: market.id },
      orderBy: { timestamp: 'desc' },
    });

    if (latestPrice) {
      // 检查价格是否过期 (5分钟)
      const age = Date.now() - latestPrice.timestamp.getTime();
      if (age < 5 * 60 * 1000) {
        priceMap.set(market.id, latestPrice.price);
      } else {
        logger.warn({ marketId: market.id, age }, 'Price is stale');
      }
    }
  }

  if (priceMap.size === 0) {
    logger.warn('No valid prices available');
    return 0;
  }

  // 获取所有开放仓位
  const positions = await prisma.position.findMany({
    where: {
      status: 'OPEN',
      marketId: { in: Array.from(priceMap.keys()) },
    },
    include: {
      market: true,
    },
  });

  if (positions.length === 0) {
    logger.debug('No open positions to check');
    return 0;
  }

  logger.debug({ positionCount: positions.length }, 'Checking positions');

  // 检查每个仓位的健康度
  const liquidatablePositions: PositionHealth[] = [];

  for (const position of positions) {
    const currentPrice = priceMap.get(position.marketId);
    if (!currentPrice) continue;

    const health = calculateHealth(position, currentPrice);

    // 更新健康度缓存
    await prisma.position.update({
      where: { id: position.id },
      data: { healthFactor: health.healthFactor },
    });

    if (health.isLiquidatable) {
      liquidatablePositions.push(health);
      logger.info(
        {
          positionId: position.id,
          userAddr: position.userAddr,
          healthFactor: health.healthFactor.toFixed(4),
          marginRatio: health.marginRatio.toFixed(6),
        },
        'Position is liquidatable'
      );
    }
  }

  if (liquidatablePositions.length === 0) {
    logger.debug('No liquidatable positions');
    return 0;
  }

  // 按健康度排序 (最低优先)
  liquidatablePositions.sort((a, b) => a.healthFactor - b.healthFactor);

  // 执行清算
  let liquidatedCount = 0;
  for (const position of liquidatablePositions) {
    const success = await executeLiquidation(position, liquidatorAccount);
    if (success) {
      liquidatedCount++;
    }

    // 每次清算后短暂延迟，避免 nonce 冲突
    await new Promise((resolve) => setTimeout(resolve, 1000));
  }

  logger.info(
    {
      checked: positions.length,
      liquidatable: liquidatablePositions.length,
      liquidated: liquidatedCount,
    },
    'Liquidation check cycle completed'
  );

  return liquidatedCount;
}

// ========== 服务控制 ==========

let isRunning = false;
let isProcessing = false; // 互斥标志，防止并发执行
let intervalId: Timer | null = null;

/**
 * 启动清算器
 * 使用递归 setTimeout 确保串行执行，避免并发清算和 nonce 冲突
 */
export function startLiquidator(): void {
  if (isRunning) {
    logger.warn('Liquidator is already running');
    return;
  }

  isRunning = true;
  logger.info({ interval: config.LIQUIDATOR_POLL_INTERVAL }, 'Starting liquidator');

  // 使用递归 setTimeout 而非 setInterval，确保串行执行
  const scheduleNext = () => {
    if (!isRunning) return;

    intervalId = setTimeout(async () => {
      if (isProcessing) {
        logger.debug('Previous liquidation check still running, skipping this cycle');
        scheduleNext();
        return;
      }

      isProcessing = true;
      try {
        await runLiquidationCheck();
      } catch (error) {
        logger.error({ error }, 'Liquidation check failed');
      } finally {
        isProcessing = false;
        scheduleNext();
      }
    }, config.LIQUIDATOR_POLL_INTERVAL);
  };

  // 立即执行一次
  (async () => {
    isProcessing = true;
    try {
      await runLiquidationCheck();
    } catch (error) {
      logger.error({ error }, 'Initial liquidation check failed');
    } finally {
      isProcessing = false;
      scheduleNext();
    }
  })();
}

/**
 * 停止清算器
 */
export function stopLiquidator(): void {
  if (!isRunning) {
    return;
  }

  isRunning = false;

  if (intervalId) {
    clearTimeout(intervalId);
    intervalId = null;
  }

  logger.info('Liquidator stopped');
}

/**
 * 检查清算器状态
 */
export function isLiquidatorRunning(): boolean {
  return isRunning;
}

/**
 * 检查是否正在处理
 */
export function isLiquidatorProcessing(): boolean {
  return isProcessing;
}

