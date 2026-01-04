/**
 * API 服务入口
 */
import 'dotenv/config';
import { serve } from '@hono/node-server';
import type { Server } from 'node:http';
import app from './app';
import { config } from './config';
import { apiLogger } from './lib/logger';
import prisma from './db/client';

let isShuttingDown = false;
let server: Server | null = null;

// 启动前检查数据库连接
async function checkDatabase() {
    try {
        await prisma.$connect();
        apiLogger.info('Database connected');
    } catch (error) {
        apiLogger.error({ error }, 'Failed to connect to database');
        process.exit(1);
    }
}

// 优雅关闭
async function gracefulShutdown(signal: string) {
    if (isShuttingDown) {
        apiLogger.info({ signal }, 'Already shutting down, forcing exit');
        process.exit(1);
    }
    isShuttingDown = true;

    apiLogger.info({ signal }, 'Received shutdown signal, stopping server...');

    try {
        if (server) {
            await new Promise<void>((resolve, reject) => {
                server!.close((err) => {
                    if (err) reject(err);
                    else resolve();
                });
            });
            apiLogger.info('HTTP server stopped');
        }

        await prisma.$disconnect();
        apiLogger.info('Database disconnected');
    } catch (error) {
        apiLogger.error({ error }, 'Error during shutdown');
    }

    apiLogger.info('Shutdown complete');
    process.exit(0);
}

// 处理信号
process.on('SIGINT', () => { void gracefulShutdown('SIGINT'); });
process.on('SIGTERM', () => { void gracefulShutdown('SIGTERM'); });

// 处理未捕获的异常
process.on('uncaughtException', (error) => {
    apiLogger.error({ error }, 'Uncaught exception');
    void gracefulShutdown('uncaughtException');
});

process.on('unhandledRejection', (reason) => {
    apiLogger.error({ reason }, 'Unhandled rejection');
    void gracefulShutdown('unhandledRejection');
});

// 启动服务（带重试）
async function startServer(retries = 5, delay = 2000): Promise<void> {
    for (let i = 0; i < retries; i++) {
        try {
            await new Promise<void>((resolve, reject) => {
                server = serve({
                    fetch: app.fetch,
                    port: config.API_PORT,
                });
                server.on('listening', () => {
                    apiLogger.info(`Server is running on http://localhost:${config.API_PORT}`);
                    resolve();
                });
                server.on('error', (err) => {
                    reject(err);
                });
            });
            return;
        } catch (error: unknown) {
            const err = error as { code?: string };
            if (err.code === 'EADDRINUSE' && i < retries - 1) {
                apiLogger.warn({ port: config.API_PORT, attempt: i + 1 }, `Port in use, retrying in ${delay}ms...`);
                await new Promise(resolve => setTimeout(resolve, delay));
            } else {
                throw error;
            }
        }
    }
}

async function main() {
    await checkDatabase();

    apiLogger.info(
        {
            port: config.API_PORT,
            chainRpc: config.CHAIN_RPC_URL,
            moduleAddress: config.MODULE_ADDRESS,
        },
        'Starting API server'
    );

    await startServer();
}

main().catch((err) => {
    apiLogger.error({ err }, 'Failed to start server');
    process.exit(1);
});
