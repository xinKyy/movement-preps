/**
 * 清算路由
 * POST /liquidations/:id/trigger - 手动触发清算（链上执行）
 * GET /liquidations - 获取清算日志
 */
import { Hono } from 'hono';
import { zValidator } from '@hono/zod-validator';
import { z } from 'zod';
import { success } from '../middleware/errorHandler';
import { apiKeyAuth } from '../middleware/auth';
import { errors } from '../lib/errors';
import prisma from '../db/client';
import { config } from '../config';
import { paginationSchema, addressSchema } from '../schemas/common';
import {
  getAdminAccount,
  getLiquidatorAccount,
  createAccountFromPrivateKey,
  liquidate as chainLiquidate,
  decodePositionKey,
  formatFixedPoint,
} from '../lib/chain';

const app = new Hono();

// POST /liquidations/:id/trigger - 手动触发清算
app.post(
  '/:id/trigger',
  apiKeyAuth,
  zValidator('param', z.object({ id: z.string() })),
  zValidator('json', z.object({
    liquidatorAddr: addressSchema,
  })),
  async (c) => {
    const { id } = c.req.valid('param');
    const { liquidatorAddr } = c.req.valid('json');

    // 查找持仓
    const position = await prisma.position.findUnique({
      where: { id },
      include: { market: true },
    });

    if (!position) {
      throw errors.positionNotFound(id);
    }

    if (position.status !== 'OPEN') {
      throw errors.validation(`Position ${id} is already ${position.status}`);
    }

    // 获取最新价格并校验新鲜度
    const latestPrice = await prisma.priceFeed.findFirst({
      where: { marketId: position.marketId },
      orderBy: { timestamp: 'desc' },
    });

    if (!latestPrice) {
      throw errors.stalePrice(position.marketId);
    }

    // 价格新鲜度校验 (5分钟)
    const PRICE_MAX_AGE_MS = 5 * 60 * 1000;
    const priceAge = Date.now() - latestPrice.timestamp.getTime();
    if (priceAge > PRICE_MAX_AGE_MS) {
      throw errors.stalePrice(position.marketId);
    }

    // 计算健康度
    const currentPrice = latestPrice.price;
    const entryPrice = position.entryPrice;
    const notional = position.notional;
    const margin = position.margin;

    // PnL
    let pnl: bigint;
    if (position.isLong) {
      pnl = (currentPrice - entryPrice) * notional / entryPrice;
    } else {
      pnl = (entryPrice - currentPrice) * notional / entryPrice;
    }

    // Equity
    const equity = margin + pnl - position.feesPaid - position.fundingPaid;

    // Margin Ratio
    const marginRatio = equity * config.PRECISION / notional;
    const maintMr = position.market.maintMr;

    // 检查是否可清算
    if (marginRatio >= maintMr) {
      throw errors.validation('Position is not liquidatable', {
        marginRatio: marginRatio.toString(),
        maintMr: maintMr.toString(),
        healthFactor: (Number(marginRatio) / Number(maintMr)).toFixed(4),
      });
    }

    // 计算清算参数（用于日志和预估）
    const equityPositive = equity > 0n ? equity : 0n;
    const liqRewardRate = position.market.liqRewardRate;
    const estimatedReward = equityPositive * liqRewardRate / config.PRECISION;
    const estimatedValueToTrader = equityPositive - estimatedReward;

    // 获取管理员账户
    const adminAccount = getAdminAccount();
    if (!adminAccount) {
      throw errors.internal('Admin account not configured');
    }
    const adminAddr = adminAccount.accountAddress.toString();

    // 获取清算器账户（用于执行交易）
    const liquidatorAccount = getLiquidatorAccount();
    if (!liquidatorAccount) {
      throw errors.internal('Liquidator account not configured');
    }

    // 从 chainId 解码 positionId
    const { positionId: chainPositionId } = decodePositionKey(position.chainId);

    // 执行链上清算交易
    const txResult = await chainLiquidate(
      liquidatorAccount,
      liquidatorAddr,
      position.userAddr,
      position.marketId,
      chainPositionId,
      adminAddr
    );

    // 创建清算日志（实际数据会通过事件监听同步更新）
    const liquidationLog = await prisma.liquidationLog.create({
      data: {
        positionId: position.id,
        marketId: position.marketId,
        traderAddr: position.userAddr,
        liquidatorAddr,
        liquidationPrice: currentPrice,
        rewardToLiquidator: estimatedReward,
        valueToTrader: estimatedValueToTrader,
        txHash: txResult.hash,
      },
    });

    // 更新持仓状态（实际状态会通过事件监听同步）
    await prisma.position.update({
      where: { id },
      data: {
        status: 'LIQUIDATED',
        closedAt: new Date(),
      },
    });

    return success(c, {
      liquidationId: liquidationLog.id,
      positionId: position.id,
      txHash: txResult.hash,
      txVersion: txResult.version.toString(),
      success: txResult.success,
      liquidationPrice: formatFixedPoint(currentPrice),
      estimatedReward: formatFixedPoint(estimatedReward),
      estimatedValueToTrader: formatFixedPoint(estimatedValueToTrader),
      liquidatedAt: liquidationLog.createdAt.toISOString(),
    });
  }
);

// GET /liquidations - 获取清算日志
app.get(
  '/',
  zValidator('query', z.object({
    trader: addressSchema.optional(),
    liquidator: addressSchema.optional(),
  }).merge(paginationSchema)),
  async (c) => {
    const { trader, liquidator, limit, offset } = c.req.valid('query');

    const where: {
      traderAddr?: string;
      liquidatorAddr?: string;
    } = {};
    
    if (trader) where.traderAddr = trader;
    if (liquidator) where.liquidatorAddr = liquidator;

    const [logs, total] = await Promise.all([
      prisma.liquidationLog.findMany({
        where,
        orderBy: { createdAt: 'desc' },
        take: limit,
        skip: offset,
        include: {
          market: { select: { symbol: true } },
          position: { select: { isLong: true, margin: true, leverage: true } },
        },
      }),
      prisma.liquidationLog.count({ where }),
    ]);

    const result = logs.map((log) => ({
      id: log.id,
      positionId: log.positionId,
      marketId: log.marketId,
      symbol: log.market.symbol,
      traderAddr: log.traderAddr,
      liquidatorAddr: log.liquidatorAddr,
      isLong: log.position.isLong,
      margin: formatFixedPoint(log.position.margin),
      leverage: formatFixedPoint(log.position.leverage),
      liquidationPrice: formatFixedPoint(log.liquidationPrice),
      rewardToLiquidator: formatFixedPoint(log.rewardToLiquidator),
      valueToTrader: formatFixedPoint(log.valueToTrader),
      txHash: log.txHash,
      createdAt: log.createdAt.toISOString(),
    }));

    return success(c, {
      liquidations: result,
      pagination: { total, limit, offset },
    });
  }
);

export default app;

