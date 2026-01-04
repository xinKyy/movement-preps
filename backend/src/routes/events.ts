/**
 * 事件路由
 * GET /events - 查询链上事件
 */
import { Hono } from 'hono';
import { zValidator } from '@hono/zod-validator';
import { z } from 'zod';
import { success } from '../middleware/errorHandler';
import prisma from '../db/client';
import { paginationSchema } from '../schemas/common';
import { apiKeyAuth } from '../middleware/auth';

const app = new Hono();

// 事件类型
const eventTypeSchema = z.enum([
  'POSITION_OPENED',
  'POSITION_CLOSED',
  'POSITION_LIQUIDATED',
  'DEPOSIT',
  'WITHDRAW',
  'FUNDING_PAID',
  'PRICE_UPDATED',
  'CONFIG_UPDATED',
  'PAUSE',
]);

// 查询参数
const getEventsQuerySchema = z.object({
  type: eventTypeSchema.optional(),
  from: z.coerce.number().optional(), // txVersion 起始
  to: z.coerce.number().optional(),   // txVersion 结束
}).merge(paginationSchema);

// GET /events - 查询链上事件
app.get(
  '/',
  zValidator('query', getEventsQuerySchema),
  async (c) => {
    const { type, from, to, limit, offset } = c.req.valid('query');

    const where: {
      type?: 'POSITION_OPENED' | 'POSITION_CLOSED' | 'POSITION_LIQUIDATED' | 'DEPOSIT' | 'WITHDRAW' | 'FUNDING_PAID' | 'PRICE_UPDATED' | 'CONFIG_UPDATED' | 'PAUSE';
      txVersion?: { gte?: bigint; lte?: bigint };
    } = {};

    if (type) where.type = type;
    if (from !== undefined || to !== undefined) {
      where.txVersion = {};
      if (from !== undefined) where.txVersion.gte = BigInt(from);
      if (to !== undefined) where.txVersion.lte = BigInt(to);
    }

    const [events, total] = await Promise.all([
      prisma.chainEvent.findMany({
        where,
        orderBy: { txVersion: 'desc' },
        take: limit,
        skip: offset,
      }),
      prisma.chainEvent.count({ where }),
    ]);

    // 获取当前游标
    const cursor = await prisma.chainEventCursor.findUnique({
      where: { id: 'main' },
    });

    const result = events.map((e) => ({
      id: e.id,
      type: e.type,
      txHash: e.txHash,
      txVersion: e.txVersion.toString(),
      blockHeight: e.blockHeight.toString(),
      data: e.data,
      createdAt: e.createdAt.toISOString(),
    }));

    return success(c, {
      events: result,
      cursor: cursor
        ? {
            lastBlockHeight: cursor.lastBlock.toString(),
            lastTxVersion: cursor.lastTxVersion.toString(),
            lastEventIndex: cursor.lastEventIndex,
            updatedAt: cursor.updatedAt.toISOString(),
          }
        : null,
      pagination: { total, limit, offset },
    });
  }
);

// GET /events/cursor - 获取事件游标状态
app.get('/cursor', async (c) => {
  const cursor = await prisma.chainEventCursor.findUnique({
    where: { id: 'main' },
  });

  if (!cursor) {
    return success(c, {
      lastBlockHeight: '0',
      lastTxVersion: '0',
      lastEventIndex: 0,
      updatedAt: null,
    });
  }

  return success(c, {
    lastBlockHeight: cursor.lastBlock.toString(),
    lastTxVersion: cursor.lastTxVersion.toString(),
    lastEventIndex: cursor.lastEventIndex,
    updatedAt: cursor.updatedAt.toISOString(),
  });
});

// GET /events/failed - 获取失败事件列表 (需要鉴权)
app.get(
  '/failed',
  apiKeyAuth,
  zValidator('query', paginationSchema),
  async (c) => {
    const { limit, offset } = c.req.valid('query');

    const [failedEvents, total] = await Promise.all([
      prisma.failedEvent.findMany({
        orderBy: { createdAt: 'desc' },
        take: limit,
        skip: offset,
      }),
      prisma.failedEvent.count(),
    ]);

    const result = failedEvents.map((e) => ({
      id: e.id,
      txVersion: e.txVersion.toString(),
      eventIndex: e.eventIndex,
      eventType: e.eventType,
      errorMessage: e.errorMessage,
      retryCount: e.retryCount,
      maxRetries: e.maxRetries,
      isSkipped: e.isSkipped,
      lastRetryAt: e.lastRetryAt?.toISOString() ?? null,
      createdAt: e.createdAt.toISOString(),
    }));

    return success(c, {
      failedEvents: result,
      pagination: { total, limit, offset },
    });
  }
);

// POST /events/failed/:id/skip - 手动标记失败事件为跳过 (需要鉴权)
app.post(
  '/failed/:id/skip',
  apiKeyAuth,
  zValidator('param', z.object({ id: z.string() })),
  async (c) => {
    const { id } = c.req.valid('param');

    const failedEvent = await prisma.failedEvent.update({
      where: { id },
      data: { isSkipped: true },
    });

    return success(c, {
      id: failedEvent.id,
      txVersion: failedEvent.txVersion.toString(),
      eventIndex: failedEvent.eventIndex,
      isSkipped: failedEvent.isSkipped,
    });
  }
);

// POST /events/failed/:id/retry - 重置失败事件以便重试 (需要鉴权)
app.post(
  '/failed/:id/retry',
  apiKeyAuth,
  zValidator('param', z.object({ id: z.string() })),
  async (c) => {
    const { id } = c.req.valid('param');

    const failedEvent = await prisma.failedEvent.update({
      where: { id },
      data: {
        retryCount: 0,
        isSkipped: false,
      },
    });

    return success(c, {
      id: failedEvent.id,
      txVersion: failedEvent.txVersion.toString(),
      eventIndex: failedEvent.eventIndex,
      retryCount: failedEvent.retryCount,
      isSkipped: failedEvent.isSkipped,
    });
  }
);

export default app;

