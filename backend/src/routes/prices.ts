/**
 * 价格路由
 * GET /prices - 获取最近价格
 * POST /prices - 写入价格 (管理接口)
 */
import { Hono } from 'hono';
import { zValidator } from '@hono/zod-validator';
import { success } from '../middleware/errorHandler';
import { apiKeyAuth } from '../middleware/auth';
import prisma from '../db/client';
import { getPricesQuerySchema, updatePriceSchema, batchUpdatePricesSchema } from '../schemas/prices';
import { config } from '../config';
import { formatFixedPoint } from '../lib/chain';

const app = new Hono();

// GET /prices - 获取最近价格
app.get(
  '/',
  zValidator('query', getPricesQuerySchema),
  async (c) => {
    const { marketId, limit } = c.req.valid('query');

    const where = marketId !== undefined ? { marketId } : {};

    const prices = await prisma.priceFeed.findMany({
      where,
      orderBy: { timestamp: 'desc' },
      take: limit,
      include: {
        market: {
          select: { symbol: true },
        },
      },
    });

    const result = prices.map((p) => ({
      id: p.id,
      marketId: p.marketId,
      symbol: p.market.symbol,
      price: formatFixedPoint(p.price),
      source: p.source,
      timestamp: p.timestamp.toISOString(),
    }));

    return success(c, result);
  }
);

// POST /prices - 写入价格 (管理接口)
app.post(
  '/',
  apiKeyAuth,
  zValidator('json', updatePriceSchema),
  async (c) => {
    const data = c.req.valid('json');

    // 将价格转换为固定点数 (1e8)
    const priceBigInt = BigInt(Math.floor(data.price * Number(config.PRECISION)));

    const priceFeed = await prisma.priceFeed.create({
      data: {
        marketId: data.marketId,
        price: priceBigInt,
        source: data.source,
        signature: data.signature,
        timestamp: new Date(),
      },
    });

    return success(c, {
      id: priceFeed.id,
      marketId: priceFeed.marketId,
      price: formatFixedPoint(priceFeed.price),
      source: priceFeed.source,
      timestamp: priceFeed.timestamp.toISOString(),
    }, 201);
  }
);

// POST /prices/batch - 批量写入价格 (管理接口)
app.post(
  '/batch',
  apiKeyAuth,
  zValidator('json', batchUpdatePricesSchema),
  async (c) => {
    const { prices } = c.req.valid('json');

    const now = new Date();
    const data = prices.map((p) => ({
      marketId: p.marketId,
      price: BigInt(Math.floor(p.price * Number(config.PRECISION))),
      source: p.source,
      signature: p.signature,
      timestamp: now,
    }));

    const result = await prisma.priceFeed.createMany({
      data,
    });

    return success(c, {
      created: result.count,
      timestamp: now.toISOString(),
    }, 201);
  }
);

// GET /prices/staleness/:marketId - 检查链上价格是否过期
app.get(
  '/staleness/:marketId',
  async (c) => {
    const marketId = parseInt(c.req.param('marketId'));

    if (isNaN(marketId)) {
      return c.json({ data: null, error: 'Invalid market ID' }, 400);
    }

    // 从链上检查价格是否过期
    const { isPriceStale, getOraclePrice } = await import('../lib/chain');

    let chainIsStale = true;
    let oraclePrice = null;

    try {
      chainIsStale = await isPriceStale(config.ORACLE_ADDRESS, marketId);
      oraclePrice = await getOraclePrice(config.ORACLE_ADDRESS, marketId);
    } catch (e) {
      // 链上查询失败，继续使用数据库价格
    }

    // 获取数据库中最新价格
    const dbPrice = await prisma.priceFeed.findFirst({
      where: { marketId },
      orderBy: { timestamp: 'desc' },
    });

    // 计算数据库价格年龄
    const dbAgeSeconds = dbPrice ? Math.floor((Date.now() - dbPrice.timestamp.getTime()) / 1000) : null;

    // 如果数据库价格在5分钟内，认为价格有效（即使链上查询失败）
    const MAX_DB_PRICE_AGE = 300; // 5 minutes
    const dbPriceIsFresh = dbAgeSeconds !== null && dbAgeSeconds < MAX_DB_PRICE_AGE;

    // 只有当链上确认过期且数据库也过期时，才认为价格过期
    const isStale = chainIsStale && !dbPriceIsFresh;

    return success(c, {
      marketId,
      isStale,
      chainPrice: oraclePrice ? {
        price: formatFixedPoint(oraclePrice.price),
        timestamp: oraclePrice.timestamp.toString(),
        ageSeconds: oraclePrice.timestamp > 0n
          ? Math.floor((Date.now() * 1000 - Number(oraclePrice.timestamp)) / 1000000)
          : null,
      } : null,
      dbPrice: dbPrice ? {
        price: formatFixedPoint(dbPrice.price),
        timestamp: dbPrice.timestamp.toISOString(),
        ageSeconds: dbAgeSeconds,
      } : null,
    });
  }
);

// POST /prices/refresh/:marketId - 立即刷新链上价格 (需要管理员)
app.post(
  '/refresh/:marketId',
  async (c) => {
    const marketId = parseInt(c.req.param('marketId'));

    if (isNaN(marketId)) {
      return c.json({ data: null, error: 'Invalid market ID' }, 400);
    }

    const { getAdminAccount, updatePrice, isPriceStale, getOraclePrice, formatFixedPoint: formatFp } = await import('../lib/chain');

    // 获取数据库中最新价格
    const dbPrice = await prisma.priceFeed.findFirst({
      where: { marketId },
      orderBy: { timestamp: 'desc' },
    });

    if (!dbPrice) {
      return c.json({ data: null, error: 'No price data available for this market' }, 404);
    }

    // 计算数据库价格年龄
    const dbAgeSeconds = Math.floor((Date.now() - dbPrice.timestamp.getTime()) / 1000);
    const MAX_DB_PRICE_AGE = 300; // 5 minutes

    // 如果数据库价格已经是新鲜的，直接返回成功
    if (dbAgeSeconds < MAX_DB_PRICE_AGE) {
      return success(c, {
        marketId,
        wasStale: false,
        isNowStale: false,
        txHash: null,
        success: true,
        message: 'Database price is already fresh',
        dbPrice: {
          price: formatFixedPoint(dbPrice.price),
          timestamp: dbPrice.timestamp.toISOString(),
          ageSeconds: dbAgeSeconds,
        },
      });
    }

    // 获取管理员账户
    const adminAccount = getAdminAccount();
    if (!adminAccount) {
      return c.json({ data: null, error: 'Admin account not configured' }, 500);
    }

    try {
      // 更新链上价格
      const txResult = await updatePrice(
        adminAccount,
        config.ORACLE_ADDRESS,
        marketId,
        dbPrice.price
      );

      // 获取更新后的链上价格
      let newOraclePrice = null;
      let isNowStale = false;
      try {
        newOraclePrice = await getOraclePrice(config.ORACLE_ADDRESS, marketId);
        isNowStale = await isPriceStale(config.ORACLE_ADDRESS, marketId);
      } catch (e) {
        // 链上查询失败，忽略
      }

      return success(c, {
        marketId,
        wasStale: true,
        isNowStale,
        txHash: txResult.hash,
        success: txResult.success,
        newChainPrice: newOraclePrice ? {
          price: formatFp(newOraclePrice.price),
          timestamp: newOraclePrice.timestamp.toString(),
        } : null,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Unknown error';
      return c.json({ data: null, error: `Failed to refresh price: ${message}` }, 500);
    }
  }
);

export default app;

