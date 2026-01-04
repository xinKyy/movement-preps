/**
 * 订单相关 Schema
 */
import { z } from 'zod';
import { addressSchema, marketIdSchema, leverageSchema, marginSchema, slippageSchema } from './common';

// 订单方向
export const sideSchema = z.enum(['LONG', 'SHORT']);

// 下单请求
export const createOrderSchema = z.object({
    userAddr: addressSchema,
    marketId: marketIdSchema,
    side: sideSchema,
    margin: marginSchema,
    leverage: leverageSchema,
    slippage: slippageSchema,
    acceptablePrice: z.coerce.number().positive().optional(), // 可接受的价格
});

export type CreateOrderInput = z.infer<typeof createOrderSchema>;

// 平仓请求
export const closeOrderSchema = z.object({
    userAddr: addressSchema,
    positionId: z.string(),
    minExitPrice: z.coerce.number().positive().optional(), // 滑点保护
});

export type CloseOrderInput = z.infer<typeof closeOrderSchema>;

