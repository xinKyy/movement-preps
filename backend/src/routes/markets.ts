/**
 * 市场路由
 * GET /markets - 获取市场列表
 * GET /markets/:id - 获取市场详情
 */
import { Hono } from 'hono';
import { zValidator } from '@hono/zod-validator';
import { z } from 'zod';
import { success } from '../middleware/errorHandler';
import { errors } from '../lib/errors';
import prisma from '../db/client';
import { marketIdSchema } from '../schemas/common';
import { formatFixedPoint } from '../lib/chain';

const app = new Hono();

// GET /markets - 获取所有市场
app.get('/', async (c) => {
  const markets = await prisma.market.findMany({
    orderBy: { id: 'asc' },
  });

  // 转换固定点数为人类可读格式
  const result = markets.map((m) => ({
    id: m.id,
    symbol: m.symbol,
    baseAsset: m.baseAsset,
    quoteAsset: m.quoteAsset,
    maxLeverage: formatFixedPoint(m.maxLeverage),
    initMr: formatFixedPoint(m.initMr),
    maintMr: formatFixedPoint(m.maintMr),
    feeRate: formatFixedPoint(m.feeRate),
    liqRewardRate: formatFixedPoint(m.liqRewardRate),
    settlementTokenId: m.settlementTokenId,
    isActive: m.isActive,
    createdAt: m.createdAt.toISOString(),
    updatedAt: m.updatedAt.toISOString(),
  }));

  return success(c, result);
});

// GET /markets/:id - 获取市场详情
app.get(
  '/:id',
  zValidator('param', z.object({ id: marketIdSchema })),
  async (c) => {
    const { id } = c.req.valid('param');

    const market = await prisma.market.findUnique({
      where: { id },
      include: {
        priceFeeds: {
          orderBy: { timestamp: 'desc' },
          take: 1,
        },
        _count: {
          select: {
            positions: { where: { status: 'OPEN' } },
          },
        },
      },
    });

    if (!market) {
      throw errors.marketNotFound(id);
    }

    const latestPrice = market.priceFeeds[0];

    return success(c, {
      id: market.id,
      symbol: market.symbol,
      baseAsset: market.baseAsset,
      quoteAsset: market.quoteAsset,
      maxLeverage: formatFixedPoint(market.maxLeverage),
      initMr: formatFixedPoint(market.initMr),
      maintMr: formatFixedPoint(market.maintMr),
      feeRate: formatFixedPoint(market.feeRate),
      liqRewardRate: formatFixedPoint(market.liqRewardRate),
      settlementTokenId: market.settlementTokenId,
      isActive: market.isActive,
      openPositions: market._count.positions,
      latestPrice: latestPrice
        ? {
            price: formatFixedPoint(latestPrice.price),
            timestamp: latestPrice.timestamp.toISOString(),
            source: latestPrice.source,
          }
        : null,
      createdAt: market.createdAt.toISOString(),
      updatedAt: market.updatedAt.toISOString(),
    });
  }
);

export default app;

