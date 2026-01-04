/**
 * 事件同步器 Worker
 * 独立进程运行: npm run event-syncer 或 npx tsx src/workers/eventSyncerWorker.ts
 *
 * 自动从链上索引器拉取仓位事件，同步到数据库
 */
import 'dotenv/config';
import { startEventSyncer, stopEventSyncer } from '../services/eventSyncer';
import { eventSyncerLogger as logger } from '../lib/logger';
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
        stopEventSyncer();
        logger.info('Event syncer stopped');

        await prisma.$disconnect();
        logger.info('Database disconnected');
    } catch (error) {
        logger.error({ error }, 'Error during shutdown');
    }

    logger.info('Shutdown complete');
    process.exit(0);
}

// 处理信号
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

        startEventSyncer();

        logger.info('Event syncer worker started. Press Ctrl+C to stop.');
    } catch (error) {
        logger.error({ error }, 'Failed to start event syncer worker');
        process.exit(1);
    }
}

main();
