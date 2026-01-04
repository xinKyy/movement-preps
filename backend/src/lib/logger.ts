/**
 * 日志模块
 * 使用 pino 提供结构化日志
 */
import pino from 'pino';
import { config } from '../config';

export const logger = pino({
  level: config.LOG_LEVEL,
  transport: {
    target: 'pino-pretty',
    options: {
      colorize: true,
      translateTime: 'SYS:standard',
      ignore: 'pid,hostname',
    },
  },
});

// 创建子日志器
export const createLogger = (name: string) => logger.child({ name });

// 预定义的服务日志器
export const apiLogger = createLogger('api');
export const chainLogger = createLogger('chain');
export const priceFeederLogger = createLogger('price-feeder');
export const liquidatorLogger = createLogger('liquidator');
export const eventSyncerLogger = createLogger('event-syncer');

