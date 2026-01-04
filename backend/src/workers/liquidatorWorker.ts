/**
 * 清算器 Worker
 * 独立进程运行: npm run liquidator 或 npx tsx src/workers/liquidatorWorker.ts
 * 
 * 注意：由于 Aptos SDK 使用的 got 库与 Bun 存在兼容性问题，
 * 建议使用 Node.js (tsx) 运行此服务。
 */
import 'dotenv/config';
import { startLiquidator, stopLiquidator } from '../services/liquidator';
import { startEventListener, stopEventListener } from '../services/eventListener';
import { liquidatorLogger as logger } from '../lib/logger';
import prisma from '../db/client';

let isShuttingDown = false;

// 优雅关闭
async function gracefulShutdown(signal: string) {
  if (isShuttingDown) {
    logger.info({ signal }, 'Already shutting down, forcing exit');
    process.exit(1);
  }
  isShuttingDown = true;
  
  logger.info({ signal }, 'Received shutdown signal, stopping services...');
  
  try {
    stopLiquidator();
    logger.info('Liquidator stopped');
    
    stopEventListener();
    logger.info('Event listener stopped');
    
    await prisma.$disconnect();
    logger.info('Database disconnected');
  } catch (error) {
    logger.error({ error }, 'Error during shutdown');
  }
  
  logger.info('Shutdown complete');
  process.exit(0);
}

// 处理信号 - 使用 void 来表示我们有意不等待 Promise
process.on('SIGINT', () => { void gracefulShutdown('SIGINT'); });
process.on('SIGTERM', () => { void gracefulShutdown('SIGTERM'); });

// 处理未捕获的异常
process.on('uncaughtException', (error) => {
  logger.error({ error }, 'Uncaught exception');
  void gracefulShutdown('uncaughtException');
});

process.on('unhandledRejection', (reason) => {
  logger.error({ reason }, 'Unhandled rejection');
  void gracefulShutdown('unhandledRejection');
});

// 启动
async function main() {
  try {
    await prisma.$connect();
    logger.info('Database connected');

    // 启动事件监听器 (同步链上状态)
    startEventListener();

    // 启动清算器
    startLiquidator();

    logger.info('Liquidator worker started. Press Ctrl+C to stop.');
  } catch (error) {
    logger.error({ error }, 'Failed to start liquidator worker');
    process.exit(1);
  }
}

main();

