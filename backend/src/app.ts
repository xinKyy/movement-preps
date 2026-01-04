/**
 * Hono App 配置
 */
import { Hono } from 'hono';
import { cors } from 'hono/cors';
import { logger as honoLogger } from 'hono/logger';
import { prettyJSON } from 'hono/pretty-json';
import { errorHandler } from './middleware/errorHandler';
import { apiLogger } from './lib/logger';

// 导入路由
import healthRoutes from './routes/health';
import marketsRoutes from './routes/markets';
import pricesRoutes from './routes/prices';
import positionsRoutes from './routes/positions';
import ordersRoutes from './routes/orders';
import liquidationsRoutes from './routes/liquidations';
import eventsRoutes from './routes/events';

// 创建 app
const app = new Hono();

// ========== 全局中间件 ==========

// CORS
app.use('*', cors());

// JSON 美化 (开发模式)
app.use('*', prettyJSON());

// 请求日志
app.use('*', async (c, next) => {
  const start = Date.now();
  await next();
  const ms = Date.now() - start;
  apiLogger.info(
    {
      method: c.req.method,
      path: c.req.path,
      status: c.res.status,
      duration: ms,
    },
    'Request completed'
  );
});

// ========== 路由挂载 ==========

app.route('/', healthRoutes);
app.route('/markets', marketsRoutes);
app.route('/prices', pricesRoutes);
app.route('/positions', positionsRoutes);
app.route('/orders', ordersRoutes);
app.route('/liquidations', liquidationsRoutes);
app.route('/events', eventsRoutes);

// ========== 404 处理 ==========
app.notFound((c) => {
  return c.json(
    {
      data: null,
      error: {
        code: 'NOT_FOUND',
        message: `Route ${c.req.method} ${c.req.path} not found`,
      },
    },
    404
  );
});

// ========== 错误处理 ==========
app.onError(errorHandler);

export default app;

