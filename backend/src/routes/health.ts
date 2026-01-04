/**
 * 健康检查路由
 * GET /health
 */
import { Hono } from 'hono';
import { success } from '../middleware/errorHandler';
import prisma from '../db/client';

const app = new Hono();

app.get('/health', async (c) => {
  let dbStatus = 'ok';
  try {
    await prisma.$queryRaw`SELECT 1`;
  } catch {
    dbStatus = 'error';
  }

  return success(c, {
    status: 'ok',
    timestamp: new Date().toISOString(),
    services: {
      api: 'ok',
      database: dbStatus,
    },
  });
});

export default app;

