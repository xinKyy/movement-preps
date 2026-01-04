/**
 * 统一错误处理中间件
 */
import type { Context } from 'hono';
import { ZodError } from 'zod';
import { AppError, ErrorCodes } from '../lib/errors';
import { apiLogger } from '../lib/logger';

/**
 * 统一响应格式
 */
export interface ApiResponse<T> {
  data: T | null;
  error: {
    code: string;
    message: string;
    details?: unknown;
  } | null;
}

/**
 * 成功响应
 */
export function success<T>(c: Context, data: T, status: number = 200) {
  return c.json<ApiResponse<T>>(
    {
      data,
      error: null,
    },
    status
  );
}

/**
 * 错误响应
 */
export function error(
  c: Context,
  code: string,
  message: string,
  status: number = 400,
  details?: unknown
) {
  return c.json<ApiResponse<null>>(
    {
      data: null,
      error: { code, message, details },
    },
    status
  );
}

/**
 * 全局错误处理器
 */
export function errorHandler(err: Error, c: Context) {
  apiLogger.error({ err }, 'Request error');

  // AppError - 业务错误
  if (err instanceof AppError) {
    return error(c, err.code, err.message, err.statusCode, err.details);
  }

  // Zod 验证错误
  if (err instanceof ZodError) {
    const details = err.errors.map((e) => ({
      path: e.path.join('.'),
      message: e.message,
    }));
    return error(c, ErrorCodes.VALIDATION_ERROR, 'Validation failed', 400, details);
  }

  // Prisma 错误
  if (err.constructor.name === 'PrismaClientKnownRequestError') {
    const prismaErr = err as { code: string; meta?: unknown };
    return error(c, 'DATABASE_ERROR', `Database error: ${prismaErr.code}`, 500);
  }

  // 未知错误
  return error(c, ErrorCodes.INTERNAL_ERROR, 'Internal server error', 500);
}

