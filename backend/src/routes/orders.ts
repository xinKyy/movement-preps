/**
 * 订单路由
 * POST /orders - 下单 (开仓)
 * POST /orders/close - 平仓
 * 
 * 注意：开仓需要用户签名，后端返回交易 payload 供前端签名提交
 * 平仓支持两种模式：
 * 1. 用户自己平仓：返回交易 payload
 * 2. 管理员强制平仓：后端执行（需要 apiKeyAuth）
 */
import { Hono } from 'hono';
import { zValidator } from '@hono/zod-validator';
import { z } from 'zod';
import { success } from '../middleware/errorHandler';
import { apiKeyAuth } from '../middleware/auth';
import { errors } from '../lib/errors';
import prisma from '../db/client';
import { apiLogger } from '../lib/logger';
import { createOrderSchema, closeOrderSchema } from '../schemas/orders';
import { config } from '../config';
import { 
  getAdminAccount, 
  closePosition as chainClosePosition,
  toFixedPoint,
  encodePositionKey,
  decodePositionKey,
  formatFixedPoint,
  getPositionOwner,
  getAccountEvents,
} from '../lib/chain';

const app = new Hono();

// POST /orders - 开仓
app.post(
  '/',
  zValidator('json', createOrderSchema),
  async (c) => {
    const data = c.req.valid('json');

    // 验证市场存在且活跃
    const market = await prisma.market.findUnique({
      where: { id: data.marketId },
    });

    if (!market) {
      throw errors.marketNotFound(data.marketId);
    }

    if (!market.isActive) {
      throw errors.validation(`Market ${data.marketId} is not active`);
    }

    // 验证杠杆
    const maxLeverage = Number(market.maxLeverage) / Number(config.PRECISION);
    if (data.leverage > maxLeverage) {
      throw errors.validation(`Leverage ${data.leverage} exceeds max ${maxLeverage}`);
    }

    // 获取最新价格
    const latestPrice = await prisma.priceFeed.findFirst({
      where: { marketId: data.marketId },
      orderBy: { timestamp: 'desc' },
    });

    if (!latestPrice) {
      throw errors.stalePrice(data.marketId);
    }

    // 滑点检查
    const currentPrice = Number(latestPrice.price) / Number(config.PRECISION);
    if (data.acceptablePrice) {
      if (data.side === 'LONG' && currentPrice > data.acceptablePrice) {
        throw errors.validation(`Price ${currentPrice} exceeds acceptable ${data.acceptablePrice}`);
      }
      if (data.side === 'SHORT' && currentPrice < data.acceptablePrice) {
        throw errors.validation(`Price ${currentPrice} below acceptable ${data.acceptablePrice}`);
      }
    }

    // 计算仓位参数（链上使用固定点数）
    const marginBigInt = toFixedPoint(data.margin);
    const leverageBigInt = toFixedPoint(data.leverage);
    const acceptablePriceBigInt = data.acceptablePrice 
      ? toFixedPoint(data.acceptablePrice)
      : undefined;

    // 获取管理员地址
    const adminAccount = getAdminAccount();
    if (!adminAccount) {
      throw errors.internal('Admin account not configured');
    }
    const adminAddr = adminAccount.accountAddress.toString();

    // 构建链上交易 payload（需要用户签名）
    // 开仓需要用户自己签名发送交易，后端返回交易参数
    const MODULE_ADDR = config.MODULE_ADDRESS;
    
    const txPayload = acceptablePriceBigInt !== undefined
      ? {
          function: `${MODULE_ADDR}::perps::open_position_with_slippage_entry`,
          functionArguments: [
            data.marketId,
            data.side === 'LONG',
            marginBigInt.toString(),
            leverageBigInt.toString(),
            adminAddr,
            acceptablePriceBigInt.toString(),
          ],
        }
      : {
          function: `${MODULE_ADDR}::perps::open_position_entry`,
          functionArguments: [
            data.marketId,
            data.side === 'LONG',
            marginBigInt.toString(),
            leverageBigInt.toString(),
            adminAddr,
          ],
        };

    // 确保用户存在
    await prisma.user.upsert({
      where: { address: data.userAddr },
      create: { address: data.userAddr },
      update: {},
    });

    // 返回交易 payload，供前端签名提交
    // 实际的持仓记录会通过事件监听同步
    return success(c, {
      message: 'Transaction payload generated. Please sign and submit to chain.',
      txPayload,
      params: {
        userAddr: data.userAddr,
        marketId: data.marketId,
        side: data.side,
        margin: data.margin,
        leverage: data.leverage,
        currentPrice: formatFixedPoint(latestPrice.price),
        acceptablePrice: data.acceptablePrice ?? null,
      },
    }, 200);
  }
);

// POST /orders/close - 用户平仓（返回交易 payload）
app.post(
  '/close',
  zValidator('json', closeOrderSchema),
  async (c) => {
    const data = c.req.valid('json');

    // 查找持仓
    const position = await prisma.position.findUnique({
      where: { id: data.positionId },
      include: { market: true },
    });

    if (!position) {
      throw errors.positionNotFound(data.positionId);
    }

    if (position.status !== 'OPEN') {
      throw errors.validation(`Position ${data.positionId} is already ${position.status}`);
    }

    if (position.userAddr !== data.userAddr) {
      throw errors.forbidden('Not position owner');
    }

    // 获取最新价格
    const latestPrice = await prisma.priceFeed.findFirst({
      where: { marketId: position.marketId },
      orderBy: { timestamp: 'desc' },
    });

    if (!latestPrice) {
      throw errors.stalePrice(position.marketId);
    }

    // 滑点检查
    const currentPrice = Number(latestPrice.price) / Number(config.PRECISION);
    if (data.minExitPrice) {
      if (position.isLong && currentPrice < data.minExitPrice) {
        throw errors.validation(`Price ${currentPrice} below min ${data.minExitPrice}`);
      }
      if (!position.isLong && currentPrice > data.minExitPrice) {
        throw errors.validation(`Price ${currentPrice} above max ${data.minExitPrice}`);
      }
    }

    // 计算预估 PnL
    const entryPrice = position.entryPrice;
    const exitPrice = latestPrice.price;
    const notional = position.notional;
    let pnl: bigint;

    if (position.isLong) {
      pnl = (exitPrice - entryPrice) * notional / entryPrice;
    } else {
      pnl = (entryPrice - exitPrice) * notional / entryPrice;
    }

    // 预估 Payout
    let estimatedPayout = position.margin + pnl - position.feesPaid - position.fundingPaid;
    if (estimatedPayout < 0n) estimatedPayout = 0n;

    // 从 chainId 解码 positionId（直接使用数据库中的值，不进行链上验证）
    const { positionId: chainPositionId } = decodePositionKey(position.chainId);
    
    apiLogger.debug({
      chainId: position.chainId.toString(),
      chainPositionId: chainPositionId.toString(),
      marketId: position.marketId,
      userAddr: data.userAddr,
    }, 'Decoded chainId for closing position');

    // 获取管理员地址（用于构建交易 payload）
    const adminAccount = getAdminAccount();
    if (!adminAccount) {
      throw errors.internal('Admin account not configured');
    }
    const adminAddr = adminAccount.accountAddress.toString();

    const minExitPriceBigInt = data.minExitPrice 
      ? toFixedPoint(data.minExitPrice)
      : undefined;

    // 构建链上交易 payload（需要用户签名）
    const MODULE_ADDR = config.MODULE_ADDRESS;
    
    const txPayload = minExitPriceBigInt !== undefined
      ? {
          function: `${MODULE_ADDR}::perps::close_position_by_trader_with_slippage_entry`,
          functionArguments: [
            position.marketId,
            chainPositionId.toString(),
            adminAddr,
            minExitPriceBigInt.toString(),
          ],
        }
      : {
          function: `${MODULE_ADDR}::perps::close_position_by_trader_entry`,
          functionArguments: [
            position.marketId,
            chainPositionId.toString(),
            adminAddr,
          ],
        };

    // 返回交易 payload，供前端签名提交
    return success(c, {
      message: 'Transaction payload generated. Please sign and submit to chain.',
      txPayload,
      params: {
        positionId: position.id,
        chainId: position.chainId.toString(),
        chainPositionId: chainPositionId.toString(),
        marketId: position.marketId,
        currentPrice: formatFixedPoint(exitPrice),
        estimatedPnl: formatFixedPoint(pnl),
        estimatedPayout: formatFixedPoint(estimatedPayout),
      },
    });
  }
);

// POST /orders/close/admin - 管理员强制平仓（需要鉴权，后端执行）
app.post(
  '/close/admin',
  apiKeyAuth,
  zValidator('json', z.object({
    positionId: z.string(),
    minExitPrice: z.number().positive().optional(),
  })),
  async (c) => {
    const data = c.req.valid('json');

    // 查找持仓
    const position = await prisma.position.findUnique({
      where: { id: data.positionId },
      include: { market: true },
    });

    if (!position) {
      throw errors.positionNotFound(data.positionId);
    }

    if (position.status !== 'OPEN') {
      throw errors.validation(`Position ${data.positionId} is already ${position.status}`);
    }

    // 获取最新价格
    const latestPrice = await prisma.priceFeed.findFirst({
      where: { marketId: position.marketId },
      orderBy: { timestamp: 'desc' },
    });

    if (!latestPrice) {
      throw errors.stalePrice(position.marketId);
    }

    // 获取管理员账户
    const adminAccount = getAdminAccount();
    if (!adminAccount) {
      throw errors.internal('Admin account not configured');
    }

    // 从 chainId 解码 positionId
    const { positionId: chainPositionId } = decodePositionKey(position.chainId);
    const minExitPriceBigInt = data.minExitPrice 
      ? toFixedPoint(data.minExitPrice)
      : undefined;

    // 执行链上平仓交易
    const txResult = await chainClosePosition(
      adminAccount,
      position.userAddr,
      position.marketId,
      chainPositionId,
      minExitPriceBigInt
    );

    // 更新持仓状态（实际状态会通过事件监听同步）
    const updatedPosition = await prisma.position.update({
      where: { id: data.positionId },
      data: {
        status: 'CLOSED',
        closedAt: new Date(),
      },
    });

    return success(c, {
      positionId: updatedPosition.id,
      txHash: txResult.hash,
      txVersion: txResult.version.toString(),
      success: txResult.success,
      closedAt: updatedPosition.closedAt?.toISOString(),
    });
  }
);

export default app;

