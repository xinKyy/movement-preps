/**
 * API Key 认证中间件
 */
import type { Context, Next } from 'hono';
import { config } from '../config';
import { errors } from '../lib/errors';
import { apiLogger } from '../lib/logger';

/**
 * 检查是否为开发环境
 */
function isDevelopment(): boolean {
  const nodeEnv = process.env.NODE_ENV?.toLowerCase();
  return nodeEnv === 'development' || nodeEnv === 'dev' || nodeEnv === undefined;
}

/**
 * 验证 API Key
 * 用于管理接口 (POST /prices, POST /liquidations 等)
 * 
 * 安全策略：
 * - 开发环境 (NODE_ENV=development 或未设置): 如果未配置 API_KEY_SECRET，跳过验证并记录警告
 * - 生产环境 (NODE_ENV=production): 必须配置 API_KEY_SECRET，否则拒绝所有请求
 */
export async function apiKeyAuth(c: Context, next: Next) {
  const apiKey = c.req.header('x-api-key');

  // 检查是否配置了 API Key
  if (!config.API_KEY_SECRET) {
    if (isDevelopment()) {
      // 开发环境：记录警告但放行
      apiLogger.warn(
        { path: c.req.path, method: c.req.method },
        'API_KEY_SECRET not configured, skipping auth (development mode only)'
      );
      return next();
    } else {
      // 生产环境：拒绝请求
      apiLogger.error(
        { path: c.req.path, method: c.req.method },
        'API_KEY_SECRET not configured in production, blocking request'
      );
      throw errors.internal('Server misconfiguration: API authentication not properly configured');
    }
  }

  // 验证 API Key
  if (!apiKey) {
    throw errors.unauthorized('Missing API key in x-api-key header');
  }

  if (apiKey !== config.API_KEY_SECRET) {
    apiLogger.warn(
      { path: c.req.path, method: c.req.method },
      'Invalid API key attempted'
    );
    throw errors.unauthorized('Invalid API key');
  }

  return next();
}

/**
 * 可选的 API Key 认证
 * 如果提供了 API Key 则验证，未提供则跳过
 * 用于某些接口需要根据是否认证返回不同数据的场景
 */
export async function optionalApiKeyAuth(c: Context, next: Next) {
  const apiKey = c.req.header('x-api-key');

  // 未提供 API Key，跳过验证
  if (!apiKey) {
    return next();
  }

  // 提供了 API Key，必须验证
  if (!config.API_KEY_SECRET) {
    // 配置错误，但用户提供了 key，应该拒绝
    throw errors.internal('Server misconfiguration: API authentication not properly configured');
  }

  if (apiKey !== config.API_KEY_SECRET) {
    throw errors.unauthorized('Invalid API key');
  }

  // 设置标记表示已认证
  c.set('authenticated', true);

  return next();
}
