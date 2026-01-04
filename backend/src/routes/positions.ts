/**
 * 持仓路由
 * GET /positions - 获取持仓列表
 * GET /positions/:id - 获取持仓详情 + 健康度
 */
import { Hono } from 'hono';
import { zValidator } from '@hono/zod-validator';
import { z } from 'zod';
import { success, error } from '../middleware/errorHandler';
import { errors } from '../lib/errors';
import prisma from '../db/client';
import { apiLogger } from '../lib/logger';
import { addressSchema, positionStatusSchema, paginationSchema, marketIdSchema } from '../schemas/common';
import { config } from '../config';
import { formatFixedPoint, getPositionOwner, getPositionEquity, getMarginRatio, decodePositionKey, encodePositionKey, getTransactionEvents } from '../lib/chain';

const app = new Hono();

// 查询参数 schema
const getPositionsQuerySchema = z.object({
  user: addressSchema.optional(),
  marketId: marketIdSchema.optional(),
  status: positionStatusSchema.optional(),
  statuses: z.array(positionStatusSchema).optional(), // 支持查询多个状态
}).merge(paginationSchema);

// GET /positions - 获取持仓列表
app.get(
  '/',
  zValidator('query', getPositionsQuerySchema),
  async (c) => {
    const { user, marketId, status, statuses, limit, offset } = c.req.valid('query');

    const where: {
      userAddr?: string;
      marketId?: number;
      status?: 'OPEN' | 'CLOSED' | 'LIQUIDATED' | { in: ('OPEN' | 'CLOSED' | 'LIQUIDATED')[] };
    } = {};
    
    if (user) where.userAddr = user;
    if (marketId !== undefined) where.marketId = marketId;
    
    // 支持单个状态或多个状态查询
    if (statuses && statuses.length > 0) {
      where.status = { in: statuses };
    } else if (status) {
      where.status = status;
    }

    const [positions, total] = await Promise.all([
      prisma.position.findMany({
        where,
        orderBy: { openedAt: 'desc' },
        take: limit,
        skip: offset,
        include: {
          market: {
            select: { symbol: true, maintMr: true },
          },
        },
      }),
      prisma.position.count({ where }),
    ]);

    // 获取所有相关市场的最新价格
    const marketIds = [...new Set(positions.map(p => p.marketId))];
    const latestPrices = await Promise.all(
      marketIds.map(async (mId) => {
        const price = await prisma.priceFeed.findFirst({
          where: { marketId: mId },
          orderBy: { timestamp: 'desc' },
        });
        return { marketId: mId, price };
      })
    );
    const priceMap = new Map(latestPrices.map(p => [p.marketId, p.price]));

    const result = positions.map((p) => {
      const latestPrice = priceMap.get(p.marketId);
      let pnl: bigint | null = null;
      let healthFactor: number | null = null;

      // 计算实时 PnL 和 healthFactor（仅对 OPEN 状态）
      if (latestPrice && p.status === 'OPEN') {
        const currentPrice = latestPrice.price;
        const entryPrice = p.entryPrice;
        const notional = p.notional;
        const margin = p.margin;

        // PnL 计算
        const priceDiff = currentPrice - entryPrice;
        if (p.isLong) {
          pnl = (priceDiff * notional) / entryPrice;
        } else {
          pnl = (-priceDiff * notional) / entryPrice;
        }

        // Equity = margin + pnl - fees - funding
        const equity = margin + pnl - p.feesPaid - p.fundingPaid;

        // Margin Ratio = equity / notional
        const marginRatio = Number(equity * config.PRECISION / notional) / Number(config.PRECISION);

        // Health Factor = marginRatio / maintMr
        const maintMr = Number(p.market.maintMr) / Number(config.PRECISION);
        healthFactor = marginRatio / maintMr;
      }

      return {
        id: p.id,
        chainId: p.chainId.toString(),
        userAddr: p.userAddr,
        marketId: p.marketId,
        symbol: p.market.symbol,
        isLong: p.isLong,
        margin: formatFixedPoint(p.margin),
        leverage: formatFixedPoint(p.leverage),
        notional: formatFixedPoint(p.notional),
        entryPrice: formatFixedPoint(p.entryPrice),
        feesPaid: formatFixedPoint(p.feesPaid),
        fundingPaid: formatFixedPoint(p.fundingPaid),
        status: p.status,
        currentPrice: latestPrice ? formatFixedPoint(latestPrice.price) : null,
        pnl: pnl !== null ? formatFixedPoint(pnl) : null,
        healthFactor: healthFactor?.toFixed(4) ?? null,
        openedAt: p.openedAt.toISOString(),
        closedAt: p.closedAt?.toISOString() ?? null,
      };
    });

    return success(c, {
      positions: result,
      pagination: {
        total,
        limit,
        offset,
      },
    });
  }
);

// GET /positions/:id - 获取持仓详情
app.get(
  '/:id',
  zValidator('param', z.object({ id: z.string() })),
  async (c) => {
    const { id } = c.req.valid('param');

    const position = await prisma.position.findUnique({
      where: { id },
      include: {
        market: true,
        liquidationLogs: {
          orderBy: { createdAt: 'desc' },
          take: 1,
        },
      },
    });

    if (!position) {
      throw errors.positionNotFound(id);
    }

    // 获取最新价格用于计算健康度
    const latestPrice = await prisma.priceFeed.findFirst({
      where: { marketId: position.marketId },
      orderBy: { timestamp: 'desc' },
    });

    // 计算 PnL 和健康度 (如果有最新价格)
    let pnl: bigint | null = null;
    let healthFactor: number | null = null;
    let marginRatio: number | null = null;

    if (latestPrice && position.status === 'OPEN') {
      const currentPrice = latestPrice.price;
      const entryPrice = position.entryPrice;
      const notional = position.notional;
      const margin = position.margin;

      // PnL 计算: (currentPrice - entryPrice) / entryPrice * notional * (isLong ? 1 : -1)
      const priceDiff = currentPrice - entryPrice;
      if (position.isLong) {
        pnl = (priceDiff * notional) / entryPrice;
      } else {
        pnl = (-priceDiff * notional) / entryPrice;
      }

      // Equity = margin + pnl - fees - funding
      const equity = margin + pnl - position.feesPaid - position.fundingPaid;

      // Margin Ratio = equity / notional
      marginRatio = Number(equity * config.PRECISION / notional) / Number(config.PRECISION);

      // Health Factor = marginRatio / maintMr
      const maintMr = Number(position.market.maintMr) / Number(config.PRECISION);
      healthFactor = marginRatio / maintMr;
    }

    const liquidation = position.liquidationLogs[0];

    return success(c, {
      id: position.id,
      chainId: position.chainId.toString(),
      userAddr: position.userAddr,
      marketId: position.marketId,
      symbol: position.market.symbol,
      isLong: position.isLong,
      margin: formatFixedPoint(position.margin),
      leverage: formatFixedPoint(position.leverage),
      notional: formatFixedPoint(position.notional),
      entryPrice: formatFixedPoint(position.entryPrice),
      feesPaid: formatFixedPoint(position.feesPaid),
      fundingPaid: formatFixedPoint(position.fundingPaid),
      status: position.status,
      // 实时计算的字段
      currentPrice: latestPrice ? formatFixedPoint(latestPrice.price) : null,
      pnl: pnl !== null ? formatFixedPoint(pnl) : null,
      marginRatio: marginRatio?.toFixed(6) ?? null,
      healthFactor: healthFactor?.toFixed(4) ?? null,
      isLiquidatable: healthFactor !== null && healthFactor < 1,
      // 时间戳
      openedAt: position.openedAt.toISOString(),
      closedAt: position.closedAt?.toISOString() ?? null,
      // 清算信息 (如有)
      liquidation: liquidation
        ? {
            liquidatorAddr: liquidation.liquidatorAddr,
            liquidationPrice: formatFixedPoint(liquidation.liquidationPrice),
            rewardToLiquidator: formatFixedPoint(liquidation.rewardToLiquidator),
            txHash: liquidation.txHash,
            createdAt: liquidation.createdAt.toISOString(),
          }
        : null,
    });
  }
);

// POST /positions/sync - 同步仓位（从链上交易创建）
const syncPositionSchema = z.object({
  txHash: z.string(),
  userAddr: z.string(),
  marketId: z.number().int().min(0),
  isLong: z.boolean(),
  margin: z.number().positive(),
  leverage: z.number().positive(),
  entryPrice: z.number().positive(),
});

app.post(
  '/sync',
  zValidator('json', syncPositionSchema),
  async (c) => {
    const data = c.req.valid('json');

    // 获取市场信息
    const market = await prisma.market.findUnique({
      where: { id: data.marketId },
    });

    if (!market) {
      return c.json({ data: null, error: `Market ${data.marketId} not found` }, 404);
    }

    // 从交易事件中获取 positionId
    let positionId: bigint | null = null;
    try {
      apiLogger.debug({ txHash: data.txHash }, 'Fetching transaction events for position sync');
      const events = await getTransactionEvents(data.txHash);
      
      apiLogger.debug({ eventCount: events.length }, 'Transaction events fetched');
      
      // 查找 PositionOpenedEvent
      for (const event of events) {
        if ('type' in event && typeof event.type === 'string') {
          if (event.type.includes('PositionOpenedEvent')) {
            apiLogger.debug({ eventType: event.type, eventData: event.data }, 'Found PositionOpenedEvent');
            
            // 解析事件数据 - 事件数据可能是对象或字符串
            let eventData: {
              market_id?: string;
              trader?: string;
              position_id?: string;
              [key: string]: unknown;
            };
            
            if (typeof event.data === 'string') {
              try {
                eventData = JSON.parse(event.data);
              } catch {
                apiLogger.warn({ eventData: event.data }, 'Failed to parse event data as JSON');
                continue;
              }
            } else if (typeof event.data === 'object' && event.data !== null) {
              eventData = event.data as typeof eventData;
            } else {
              apiLogger.warn({ eventData: event.data }, 'Unexpected event data type');
              continue;
            }
            
            if (eventData.position_id) {
              positionId = BigInt(eventData.position_id);
              apiLogger.info({ 
                positionId: positionId.toString(), 
                marketId: eventData.market_id,
                trader: eventData.trader 
              }, 'Extracted positionId from transaction event');
              break;
            } else {
              apiLogger.warn({ eventData }, 'PositionOpenedEvent missing position_id');
            }
          }
        }
      }
      
      if (!positionId) {
        apiLogger.warn({ txHash: data.txHash, eventCount: events.length }, 'PositionId not found in transaction events');
      }
    } catch (err) {
      // 如果无法获取事件，记录警告但继续使用备用方案
      apiLogger.warn({ error: err, txHash: data.txHash }, 'Failed to get transaction events, using fallback');
    }

    // 如果无法从事件中获取 positionId，使用备用方案
    if (positionId === null) {
      apiLogger.warn({ 
        txHash: data.txHash, 
        userAddr: data.userAddr, 
        marketId: data.marketId 
      }, 'PositionId not found in events, using fallback chainId. Event syncer will sync with correct chainId.');
      
      // 使用临时 chainId（基于 txHash），但这不是最佳方案
      // 事件同步器会使用正确的 chainId 创建或更新仓位
      const tempChainId = BigInt('0x' + data.txHash.slice(2, 18));
      
      // 检查是否已存在（使用 chainId 检查）
      const existing = await prisma.position.findUnique({
        where: { chainId: tempChainId },
      });

      if (existing) {
        apiLogger.debug({ chainId: tempChainId.toString() }, 'Position with temp chainId already exists');
        return success(c, {
          id: existing.id,
          chainId: existing.chainId.toString(),
          message: 'Position already exists',
          isNew: false,
        });
      }

      // 计算 notional 和 fees
      const marginBigInt = BigInt(Math.floor(data.margin * Number(config.PRECISION)));
      const leverageBigInt = BigInt(Math.floor(data.leverage * Number(config.PRECISION)));
      const entryPriceBigInt = BigInt(Math.floor(data.entryPrice * Number(config.PRECISION)));
      const notionalBigInt = marginBigInt * leverageBigInt / config.PRECISION;
      const feesPaidBigInt = notionalBigInt * market.feeRate / config.PRECISION;

      // 确保用户存在
      await prisma.user.upsert({
        where: { address: data.userAddr },
        create: { address: data.userAddr },
        update: {},
      });

      // 创建仓位（使用临时 chainId）
      const position = await prisma.position.create({
        data: {
          chainId: tempChainId,
          userAddr: data.userAddr,
          marketId: data.marketId,
          isLong: data.isLong,
          margin: marginBigInt,
          leverage: leverageBigInt,
          notional: notionalBigInt,
          entryPrice: entryPriceBigInt,
          feesPaid: feesPaidBigInt,
          fundingPaid: 0n,
          status: 'OPEN',
          openedAt: new Date(),
        },
      });

      apiLogger.info({ 
        positionId: position.id, 
        chainId: position.chainId.toString(),
        tempChainId: true 
      }, 'Position created with temporary chainId (will be updated by event syncer)');
      
      return success(c, {
        id: position.id,
        chainId: position.chainId.toString(),
        message: 'Position synced successfully (temporary chainId, will be updated by event syncer)',
        isNew: true,
      }, 201);
    }

    // 使用正确的 positionId 生成 chainId
    const chainId = encodePositionKey(data.marketId, positionId);
    
    apiLogger.debug({ 
      marketId: data.marketId, 
      positionId: positionId.toString(), 
      chainId: chainId.toString() 
    }, 'Generated chainId from positionId');

    // 检查是否已存在（使用 chainId 作为唯一标识）
    const existing = await prisma.position.findUnique({
      where: { chainId },
    });

    if (existing) {
      apiLogger.debug({ chainId: chainId.toString() }, 'Position already exists with correct chainId');
      return success(c, {
        id: existing.id,
        chainId: existing.chainId.toString(),
        message: 'Position already exists',
        isNew: false,
      });
    }

    // 计算 notional 和 fees
    const marginBigInt = BigInt(Math.floor(data.margin * Number(config.PRECISION)));
    const leverageBigInt = BigInt(Math.floor(data.leverage * Number(config.PRECISION)));
    const entryPriceBigInt = BigInt(Math.floor(data.entryPrice * Number(config.PRECISION)));
    const notionalBigInt = marginBigInt * leverageBigInt / config.PRECISION;
    const feesPaidBigInt = notionalBigInt * market.feeRate / config.PRECISION;

    // 确保用户存在
    await prisma.user.upsert({
      where: { address: data.userAddr },
      create: { address: data.userAddr },
      update: {},
    });

    // 创建仓位（使用正确的 chainId）
    const position = await prisma.position.create({
      data: {
        chainId,
        userAddr: data.userAddr,
        marketId: data.marketId,
        isLong: data.isLong,
        margin: marginBigInt,
        leverage: leverageBigInt,
        notional: notionalBigInt,
        entryPrice: entryPriceBigInt,
        feesPaid: feesPaidBigInt,
        fundingPaid: 0n,
        status: 'OPEN',
        openedAt: new Date(),
      },
    });

    apiLogger.info({ 
      positionId: position.id, 
      chainId: position.chainId.toString(),
      userAddr: data.userAddr,
      marketId: data.marketId 
    }, 'Position synced successfully with correct chainId');
    
    return success(c, {
      id: position.id,
      chainId: position.chainId.toString(),
      message: 'Position synced successfully',
      isNew: true,
    }, 201);
  }
);

// POST /positions/:id/close - 手动标记仓位为已平仓（用于平仓交易成功后更新状态）
app.post(
  '/:id/close',
  zValidator('param', z.object({ id: z.string() })),
  zValidator('json', z.object({
    txHash: z.string().optional(),
  })),
  async (c) => {
    const { id } = c.req.valid('param');
    const { txHash } = c.req.valid('json');

    // 查找仓位
    const position = await prisma.position.findUnique({
      where: { id },
    });

    if (!position) {
      throw errors.positionNotFound(id);
    }

    if (position.status !== 'OPEN') {
      return success(c, {
        message: `Position is already ${position.status}`,
        positionId: position.id,
        status: position.status,
      });
    }

    // 更新仓位状态为已平仓
    const updatedPosition = await prisma.position.update({
      where: { id },
      data: {
        status: 'CLOSED',
        closedAt: new Date(),
      },
    });

    apiLogger.info({
      positionId: id,
      chainId: position.chainId.toString(),
      txHash,
      oldStatus: position.status,
      newStatus: updatedPosition.status,
    }, 'Manually marked position as closed');

    return success(c, {
      message: 'Position marked as closed',
      positionId: updatedPosition.id,
      status: updatedPosition.status,
      closedAt: updatedPosition.closedAt?.toISOString(),
    });
  }
);

// GET /positions/:id/verify - 验证仓位在链上的状态
app.get(
  '/:id/verify',
  zValidator('param', z.object({ id: z.string() })),
  async (c) => {
    const { id } = c.req.valid('param');

    // 从数据库获取仓位
    const position = await prisma.position.findUnique({
      where: { id },
      include: { market: true },
    });

    if (!position) {
      throw errors.positionNotFound(id);
    }

    // 解码 chainId 获取 marketId 和 positionId
    const { marketId, positionId } = decodePositionKey(position.chainId);
    const adminAddr = config.MODULE_ADDRESS;

    // 获取最新价格
    const latestPrice = await prisma.priceFeed.findFirst({
      where: { marketId: position.marketId },
      orderBy: { timestamp: 'desc' },
    });

    if (!latestPrice) {
      return c.json({ data: null, error: 'No price available for verification' }, 400);
    }

    // 链上验证
    const [chainOwner, chainEquity, chainMarginRatio] = await Promise.all([
      getPositionOwner(adminAddr, marketId, positionId),
      getPositionEquity(adminAddr, marketId, positionId, latestPrice.price),
      getMarginRatio(adminAddr, marketId, positionId, latestPrice.price),
    ]);

    // 判断链上是否存在该仓位
    const existsOnChain = chainOwner !== null;

    return success(c, {
      id: position.id,
      chainId: position.chainId.toString(),
      marketId,
      positionId: positionId.toString(),
      dbStatus: position.status,
      verification: {
        existsOnChain,
        chainOwner,
        ownerMatches: chainOwner === position.userAddr,
        chainEquity: chainEquity !== null ? formatFixedPoint(chainEquity) : null,
        chainMarginRatio: chainMarginRatio !== null ? formatFixedPoint(chainMarginRatio) : null,
        verifiedAt: new Date().toISOString(),
        priceUsed: formatFixedPoint(latestPrice.price),
      },
    });
  }
);

export default app;

