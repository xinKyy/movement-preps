/**
 * 价格相关 Schema
 */
import { z } from 'zod';
import { marketIdSchema, priceSchema, addressSchema } from './common';

// 查询价格参数
export const getPricesQuerySchema = z.object({
  marketId: marketIdSchema.optional(),
  limit: z.coerce.number().int().min(1).max(100).default(10),
});

export type GetPricesQuery = z.infer<typeof getPricesQuerySchema>;

// 写入价格请求 (管理接口)
export const updatePriceSchema = z.object({
  marketId: marketIdSchema,
  price: priceSchema,
  source: z.string().default('admin'),
  signature: z.string().optional(),
});

export type UpdatePriceInput = z.infer<typeof updatePriceSchema>;

// 批量更新价格
export const batchUpdatePricesSchema = z.object({
  prices: z.array(updatePriceSchema).min(1).max(50),
});

export type BatchUpdatePricesInput = z.infer<typeof batchUpdatePricesSchema>;

