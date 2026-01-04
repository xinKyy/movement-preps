/**
 * 错误定义
 * 统一的错误类型和错误码
 */

export class AppError extends Error {
  constructor(
    public code: string,
    message: string,
    public statusCode: number = 400,
    public details?: unknown
  ) {
    super(message);
    this.name = 'AppError';
  }
}

// ========== 错误码定义 ==========

export const ErrorCodes = {
  // 通用错误
  INTERNAL_ERROR: 'INTERNAL_ERROR',
  VALIDATION_ERROR: 'VALIDATION_ERROR',
  NOT_FOUND: 'NOT_FOUND',
  UNAUTHORIZED: 'UNAUTHORIZED',
  FORBIDDEN: 'FORBIDDEN',

  // 市场相关
  MARKET_NOT_FOUND: 'MARKET_NOT_FOUND',
  MARKET_INACTIVE: 'MARKET_INACTIVE',

  // 持仓相关
  POSITION_NOT_FOUND: 'POSITION_NOT_FOUND',
  POSITION_ALREADY_CLOSED: 'POSITION_ALREADY_CLOSED',
  INSUFFICIENT_MARGIN: 'INSUFFICIENT_MARGIN',
  EXCEEDS_MAX_LEVERAGE: 'EXCEEDS_MAX_LEVERAGE',
  SLIPPAGE_EXCEEDED: 'SLIPPAGE_EXCEEDED',

  // 清算相关
  NOT_LIQUIDATABLE: 'NOT_LIQUIDATABLE',
  LIQUIDATION_FAILED: 'LIQUIDATION_FAILED',

  // 价格相关
  STALE_PRICE: 'STALE_PRICE',
  PRICE_UPDATE_FAILED: 'PRICE_UPDATE_FAILED',

  // 链相关
  CHAIN_ERROR: 'CHAIN_ERROR',
  TX_FAILED: 'TX_FAILED',
  INSUFFICIENT_BALANCE: 'INSUFFICIENT_BALANCE',
} as const;

export type ErrorCode = (typeof ErrorCodes)[keyof typeof ErrorCodes];

// ========== 常用错误工厂函数 ==========

export const errors = {
  internal: (message = 'Internal server error', details?: unknown) =>
    new AppError(ErrorCodes.INTERNAL_ERROR, message, 500, details),

  validation: (message: string, details?: unknown) =>
    new AppError(ErrorCodes.VALIDATION_ERROR, message, 400, details),

  notFound: (resource: string) =>
    new AppError(ErrorCodes.NOT_FOUND, `${resource} not found`, 404),

  unauthorized: (message = 'Unauthorized') =>
    new AppError(ErrorCodes.UNAUTHORIZED, message, 401),

  forbidden: (message = 'Forbidden') =>
    new AppError(ErrorCodes.FORBIDDEN, message, 403),

  marketNotFound: (marketId: number) =>
    new AppError(ErrorCodes.MARKET_NOT_FOUND, `Market ${marketId} not found`, 404),

  positionNotFound: (positionId: string) =>
    new AppError(ErrorCodes.POSITION_NOT_FOUND, `Position ${positionId} not found`, 404),

  stalePrice: (marketId: number) =>
    new AppError(ErrorCodes.STALE_PRICE, `Price for market ${marketId} is stale`, 400),

  chainError: (message: string, details?: unknown) =>
    new AppError(ErrorCodes.CHAIN_ERROR, message, 500, details),
};

