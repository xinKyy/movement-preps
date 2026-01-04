/**
 * Movement SDK 封装
 * 封装链上交互逻辑
 */
import {
    Aptos,
    AptosConfig,
    Network,
    Account,
    Ed25519PrivateKey,
    AccountAddress,
    InputGenerateTransactionPayloadData,
    CommittedTransactionResponse,
    PrivateKey,
    PrivateKeyVariants,
} from '@aptos-labs/ts-sdk';
import { config } from '../config';
import { chainLogger } from './logger';
import { errors } from './errors';

// ========== 客户端初始化 ==========

const aptosConfig = new AptosConfig({
    network: Network.CUSTOM,
    fullnode: config.CHAIN_RPC_URL,
    indexer: config.CHAIN_INDEXER_URL,
});

export const aptos = new Aptos(aptosConfig);

chainLogger.info({
    fullnode: config.CHAIN_RPC_URL,
    indexer: config.CHAIN_INDEXER_URL,
}, 'Aptos client initialized');

// ========== 账户管理 ==========

/**
 * 从私钥创建账户
 * 使用 AIP-80 规范格式化私钥
 */
export function createAccountFromPrivateKey(privateKeyHex: string): Account {
    // 格式化私钥以符合 AIP-80 规范
    const formattedKey = PrivateKey.formatPrivateKey(privateKeyHex, PrivateKeyVariants.Ed25519);
    const privateKey = new Ed25519PrivateKey(formattedKey);
    return Account.fromPrivateKey({ privateKey });
}

/**
 * 获取管理员账户
 */
export function getAdminAccount(): Account | null {
    if (!config.ADMIN_PRIVATE_KEY) {
        chainLogger.warn('ADMIN_PRIVATE_KEY not configured');
        return null;
    }
    return createAccountFromPrivateKey(config.ADMIN_PRIVATE_KEY);
}

/**
 * 获取清算器账户
 */
export function getLiquidatorAccount(): Account | null {
    if (!config.LIQUIDATOR_PRIVATE_KEY) {
        chainLogger.warn('LIQUIDATOR_PRIVATE_KEY not configured');
        return null;
    }
    return createAccountFromPrivateKey(config.LIQUIDATOR_PRIVATE_KEY);
}

// ========== 交易构建与提交 ==========

/**
 * 延迟函数
 */
function delay(ms: number): Promise<void> {
    return new Promise(resolve => setTimeout(resolve, ms));
}

/**
 * 构建并提交交易
 * 完全按照官方示例格式
 */
export async function submitTransaction(
    account: Account,
    payload: InputGenerateTransactionPayloadData
): Promise<CommittedTransactionResponse> {
    const maxRetries = 3;
    const retryDelayMs = 2000;

    for (let attempt = 1; attempt <= maxRetries; attempt++) {
        try {
            // Build the transaction
            const transaction = await aptos.transaction.build.simple({
                sender: account.accountAddress,
                data: payload,
            });

            // Sign the transaction (同步方法)
            const signature = aptos.transaction.sign({
                signer: account,
                transaction,
            });

            // Submit the transaction
            const committedTxn = await aptos.transaction.submit.simple({
                transaction,
                senderAuthenticator: signature,
            });

            // Wait for transaction completion
            const response = await aptos.waitForTransaction({
                transactionHash: committedTxn.hash,
            });

            chainLogger.info({ hash: response.hash, success: response.success }, 'Transaction completed');

            if (!response.success) {
                throw new Error(`Transaction failed: ${response.hash}`);
            }

            return response;
        } catch (error) {
            const msg = error instanceof Error ? error.message : String(error);
            chainLogger.error({ error: msg, attempt }, 'Transaction attempt failed');

            if (attempt < maxRetries) {
                await delay(retryDelayMs * attempt);
            } else {
                throw error;
            }
        }
    }

    throw new Error('Transaction failed after all retries');
}

// ========== Perps 合约交互 ==========

const MODULE_ADDR = config.MODULE_ADDRESS;

/**
 * 更新价格
 * 
 * Move 合约签名: update_price_entry(updater: &signer, oracle_addr: address, market_id_val: u64, price: u64)
 */
export async function updatePrice(
    account: Account,
    oracleAddr: string,
    marketId: number,
    price: bigint
): Promise<CommittedTransactionResponse> {
    return submitTransaction(account, {
        function: `${MODULE_ADDR}::perps::update_price_entry`,
        functionArguments: [
            AccountAddress.from(oracleAddr),  // address 类型需要 AccountAddress
            BigInt(marketId),                  // u64 类型使用 BigInt
            price,                             // u64 类型 (已经是 bigint)
        ],
    });
}

/**
 * 开仓
 * 
 * Move 合约签名: open_position_entry(trader: &signer, market_id_val: u64, is_long: bool, margin: u64, leverage: u64, admin_addr: address)
 */
export async function openPosition(
    account: Account,
    marketId: number,
    isLong: boolean,
    margin: bigint,
    leverage: bigint,
    adminAddr: string,
    acceptablePrice?: bigint
): Promise<CommittedTransactionResponse> {
    if (acceptablePrice !== undefined) {
        return submitTransaction(account, {
            function: `${MODULE_ADDR}::perps::open_position_with_slippage_entry`,
            functionArguments: [
                BigInt(marketId),
                isLong,
                margin,
                leverage,
                AccountAddress.from(adminAddr),
                acceptablePrice,
            ],
        });
    }

    return submitTransaction(account, {
        function: `${MODULE_ADDR}::perps::open_position_entry`,
        functionArguments: [
            BigInt(marketId),
            isLong,
            margin,
            leverage,
            AccountAddress.from(adminAddr),
        ],
    });
}

/**
 * 平仓 (交易者自己)
 * 
 * Move 合约签名: close_position_by_trader_entry(trader: &signer, market_id_val: u64, position_id: u64, admin_addr: address)
 */
export async function closePositionByTrader(
    account: Account,
    marketId: number,
    positionId: bigint,
    adminAddr: string,
    minExitPrice?: bigint
): Promise<CommittedTransactionResponse> {
    if (minExitPrice !== undefined) {
        return submitTransaction(account, {
            function: `${MODULE_ADDR}::perps::close_position_by_trader_with_slippage_entry`,
            functionArguments: [
                BigInt(marketId),
                positionId,
                AccountAddress.from(adminAddr),
                minExitPrice,
            ],
        });
    }

    return submitTransaction(account, {
        function: `${MODULE_ADDR}::perps::close_position_by_trader_entry`,
        functionArguments: [
            BigInt(marketId),
            positionId,
            AccountAddress.from(adminAddr),
        ],
    });
}

/**
 * 平仓 (管理员)
 * 
 * Move 合约签名: close_position_entry(admin: &signer, trader_addr: address, market_id_val: u64, position_id: u64)
 */
export async function closePosition(
    adminAccount: Account,
    traderAddr: string,
    marketId: number,
    positionId: bigint,
    minExitPrice?: bigint
): Promise<CommittedTransactionResponse> {
    if (minExitPrice !== undefined) {
        return submitTransaction(adminAccount, {
            function: `${MODULE_ADDR}::perps::close_position_with_slippage_entry`,
            functionArguments: [
                AccountAddress.from(traderAddr),
                BigInt(marketId),
                positionId,
                minExitPrice,
            ],
        });
    }

    return submitTransaction(adminAccount, {
        function: `${MODULE_ADDR}::perps::close_position_entry`,
        functionArguments: [
            AccountAddress.from(traderAddr),
            BigInt(marketId),
            positionId,
        ],
    });
}

/**
 * 清算
 * 
 * Move 合约签名: liquidate_entry(liquidator: &signer, liquidator_addr: address, trader_addr: address, market_id_val: u64, position_id: u64, admin_addr: address)
 */
export async function liquidate(
    liquidatorAccount: Account,
    liquidatorAddr: string,
    traderAddr: string,
    marketId: number,
    positionId: bigint,
    adminAddr: string
): Promise<CommittedTransactionResponse> {
    return submitTransaction(liquidatorAccount, {
        function: `${MODULE_ADDR}::perps::liquidate_entry`,
        functionArguments: [
            AccountAddress.from(liquidatorAddr),
            AccountAddress.from(traderAddr),
            BigInt(marketId),
            positionId,
            AccountAddress.from(adminAddr),
        ],
    });
}

// ========== 链上数据查询 ==========

/**
 * 获取账户资源
 */
export async function getAccountResource<T>(
    accountAddress: string,
    resourceType: `${string}::${string}::${string}`
): Promise<T | null> {
    try {
        const resource = await aptos.getAccountResource({
            accountAddress: AccountAddress.from(accountAddress),
            resourceType,
        });
        return resource as T;
    } catch (error: unknown) {
        if (error instanceof Error && error.message.includes('Resource not found')) {
            return null;
        }
        throw error;
    }
}

/**
 * 获取 Oracle 价格
 */
export async function getOraclePrice(
    oracleAddr: string,
    marketId: number
): Promise<{ price: bigint; timestamp: bigint } | null> {
    try {
        const result = await aptos.view({
            payload: {
                function: `${MODULE_ADDR}::oracle::get_price`,
                functionArguments: [oracleAddr, marketId],
            },
        });

        if (result && result.length === 2) {
            return {
                price: BigInt(result[0] as string),
                timestamp: BigInt(result[1] as string),
            };
        }
        return null;
    } catch (error) {
        chainLogger.error({ error, oracleAddr, marketId }, 'Failed to get oracle price');
        return null;
    }
}

/**
 * 检查价格是否过期
 */
export async function isPriceStale(oracleAddr: string, marketId: number): Promise<boolean> {
    try {
        const result = await aptos.view({
            payload: {
                function: `${MODULE_ADDR}::oracle::is_price_stale`,
                functionArguments: [oracleAddr, marketId],
            },
        });

        return result[0] as boolean;
    } catch (error) {
        chainLogger.error({ error }, 'Failed to check price staleness');
        return true;
    }
}

/**
 * 获取仓位权益 (链上查询)
 */
export async function getPositionEquity(
    adminAddr: string,
    marketId: number,
    positionId: bigint,
    currentPrice: bigint
): Promise<bigint | null> {
    try {
        const result = await aptos.view({
            payload: {
                function: `${MODULE_ADDR}::perps::get_position_equity`,
                functionArguments: [adminAddr, marketId, positionId, currentPrice],
            },
        });

        if (result && result.length > 0) {
            return BigInt(result[0] as string);
        }
        return null;
    } catch (error) {
        chainLogger.error({ error, marketId, positionId: positionId.toString() }, 'Failed to get position equity');
        return null;
    }
}

/**
 * 获取仓位保证金率 (链上查询)
 */
export async function getMarginRatio(
    adminAddr: string,
    marketId: number,
    positionId: bigint,
    currentPrice: bigint
): Promise<bigint | null> {
    try {
        const result = await aptos.view({
            payload: {
                function: `${MODULE_ADDR}::perps::get_margin_ratio`,
                functionArguments: [adminAddr, marketId, positionId, currentPrice],
            },
        });

        if (result && result.length > 0) {
            return BigInt(result[0] as string);
        }
        return null;
    } catch (error) {
        chainLogger.error({ error, marketId, positionId: positionId.toString() }, 'Failed to get margin ratio');
        return null;
    }
}

/**
 * 获取仓位所有者 (链上查询验证)
 */
export async function getPositionOwner(
    adminAddr: string,
    marketId: number,
    positionId: bigint
): Promise<string | null> {
    try {
        const result = await aptos.view({
            payload: {
                function: `${MODULE_ADDR}::perps::get_position_owner`,
                functionArguments: [adminAddr, marketId, positionId],
            },
        });

        if (result && result.length > 0) {
            return result[0] as string;
        }
        return null;
    } catch (error) {
        chainLogger.error({ error, marketId, positionId: positionId.toString() }, 'Failed to get position owner');
        return null;
    }
}

/**
 * 获取持仓健康度
 */
export async function shouldLiquidate(
    adminAddr: string,
    marketId: number,
    positionId: bigint,
    currentPrice: bigint
): Promise<boolean> {
    try {
        const result = await aptos.view({
            payload: {
                function: `${MODULE_ADDR}::perps::should_liquidate`,
                functionArguments: [adminAddr, marketId, positionId, currentPrice],
            },
        });

        return result[0] as boolean;
    } catch (error) {
        chainLogger.error({ error }, 'Failed to check liquidation status');
        return false;
    }
}

// ========== 事件监听 ==========

/**
 * 获取账户事件
 * 使用 Indexer GraphQL 查询事件
 */
export async function getAccountEvents(
    accountAddress: string,
    eventType: string,
    start?: bigint,
    limit?: number
): Promise<Array<{
    type: string;
    data: unknown;
    transaction_version: number;
    transaction_block_height: number;
}>> {
    try {
        const query = `
      query GetEvents($accountAddress: String!, $eventType: String!, $offset: Int, $limit: Int) {
        events(
          where: {
            account_address: { _eq: $accountAddress }
            type: { _like: $eventType }
          }
          order_by: { transaction_version: asc }
          offset: $offset
          limit: $limit
        ) {
          type
          data
          transaction_version
          transaction_block_height
        }
      }
    `;

        const response = await fetch(config.CHAIN_INDEXER_URL, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                query,
                variables: {
                    accountAddress,
                    eventType: `%${eventType}%`,
                    offset: start ? Number(start) : 0,
                    limit: limit ?? 100,
                },
            }),
        });

        if (!response.ok) {
            throw new Error(`Indexer request failed: ${response.status}`);
        }

        const result = await response.json() as {
            data?: {
                events: Array<{
                    type: string;
                    data: unknown;
                    transaction_version: number;
                    transaction_block_height: number;
                }>
            }
        };
        return result.data?.events ?? [];
    } catch (error) {
        chainLogger.error({ error, accountAddress, eventType }, 'Failed to get events');
        return [];
    }
}

/**
 * 获取交易事件
 */
export async function getTransactionEvents(txHash: string) {
    try {
        const txn = await aptos.getTransactionByHash({ transactionHash: txHash });
        if ('events' in txn) {
            return txn.events;
        }
        return [];
    } catch (error) {
        chainLogger.error({ error, txHash }, 'Failed to get transaction events');
        return [];
    }
}

// ========== 工具函数 ==========

/**
 * 固定点数转换 (链上 -> 前端)
 */
export function fromFixedPoint(value: bigint, precision = config.PRECISION): number {
    return Number(value) / Number(precision);
}

/**
 * 格式化固定点数为字符串 (用于 API 响应)
 * 返回带小数的字符串，如 "100.5" 或 "0.001"
 */
export function formatFixedPoint(value: bigint, precision = config.PRECISION, decimals = 8): string {
    const num = fromFixedPoint(value, precision);
    // 移除尾部多余的零
    return parseFloat(num.toFixed(decimals)).toString();
}

/**
 * 固定点数转换 (前端 -> 链上)
 * 
 * 使用纯字符串/BigInt 计算，避免 Number 精度丢失（超过 2^53 会截断）
 * 
 * @param value - 浮点数值（如 1.5、100.123456）
 * @param precision - 精度（默认 1e8）
 * @returns BigInt 表示的固定点数
 */
export function toFixedPoint(value: number | string, precision = config.PRECISION): bigint {
    // 将输入转为字符串处理，避免浮点精度问题
    const strValue = typeof value === 'number' ? value.toString() : value;

    // 分离整数和小数部分
    const [intPart, decPart = ''] = strValue.split('.');

    // 计算精度的位数（例如 1e8 = 8 位）
    const precisionDigits = precision.toString().length - 1;

    // 将小数部分补齐或截断到精度位数
    const paddedDecimal = decPart.padEnd(precisionDigits, '0').slice(0, precisionDigits);

    // 组合整数和小数部分，直接作为 BigInt
    const combinedStr = (intPart === '-0' ? '-' : '') +
        intPart.replace('-', '') + paddedDecimal;

    // 处理负数
    const isNegative = strValue.startsWith('-');
    const absValue = BigInt(combinedStr.replace('-', ''));

    return isNegative ? -absValue : absValue;
}

/**
 * 从字符串解析固定点数（更精确的版本）
 * 适用于需要高精度的场景
 */
export function parseToFixedPoint(value: string, precision = config.PRECISION): bigint {
    return toFixedPoint(value, precision);
}

/**
 * 编码 position key (market_id << 32 | position_id)
 */
export function encodePositionKey(marketId: number, positionId: bigint): bigint {
    return (BigInt(marketId) << 32n) | (positionId & 0xFFFFFFFFn);
}

/**
 * 解码 position key
 */
export function decodePositionKey(key: bigint): { marketId: number; positionId: bigint } {
    return {
        marketId: Number(key >> 32n),
        positionId: key & 0xFFFFFFFFn,
    };
}

