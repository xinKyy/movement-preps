/**
 * 通用 Zod Schema
 */
import { z } from 'zod';

// 以太坊/Move 地址格式
export const addressSchema = z
  .string()
  .regex(/^0x[a-fA-F0-9]{1,64}$/, 'Invalid address format');

// 分页参数
export const paginationSchema = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(20),
  offset: z.coerce.number().int().min(0).default(0),
});

// 市场 ID
export const marketIdSchema = z.coerce.number().int().min(0);

// 持仓状态
export const positionStatusSchema = z.enum(['OPEN', 'CLOSED', 'LIQUIDATED']);

// BigInt 字符串 (用于链上数值)
export const bigIntStringSchema = z.string().regex(/^\d+$/, 'Must be a valid integer string');

// 价格 (固定点数, 1e8 精度)
export const priceSchema = z.coerce.number().positive();

// 杠杆 (1-200, 实际上限由市场 maxLeverage 决定)
export const leverageSchema = z.coerce.number().min(1).max(200);

// 保证金 (正数)
export const marginSchema = z.coerce.number().positive();

// 滑点 (0-1, 如 0.01 = 1%)
export const slippageSchema = z.coerce.number().min(0).max(1).default(0.01);

