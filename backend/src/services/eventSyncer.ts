/**
 * 事件同步器服务
 * 从链上索引器拉取事件，自动同步仓位数据到数据库
 */
import { config } from '../config';
import { eventSyncerLogger as logger } from '../lib/logger';
import prisma from '../db/client';
import { ChainEventType, PositionStatus, Prisma } from '@prisma/client';
import { encodePositionKey } from '../lib/chain';

// ========== 事件类型定义 ==========

interface PositionOpenedEventData {
    market_id: string;
    trader: string;
    position_id: string;
    is_long: boolean;
    margin: string;
    leverage: string;
    notional: string;
    entry_price: string;
    fee: string;
}

interface PositionClosedEventData {
    market_id: string;
    trader: string;
    position_id: string;
    exit_price: string;
    payout: string;
    pnl: string;
    is_profit: boolean;
}

interface PositionLiquidatedEventData {
    market_id: string;
    trader: string;
    liquidator: string;
    position_id: string;
    liquidation_price: string;
    reward_to_liquidator: string;
    value_to_trader: string;
}

interface IndexerEvent {
    type: string;
    data: unknown;
    transaction_version: number;
    transaction_block_height: number;
    sequence_number?: number;
}

// 核心交易事件类型映射（只处理仓位相关事件）
const CORE_EVENT_TYPE_MAP: Record<string, ChainEventType> = {
    'PositionOpenedEvent': ChainEventType.POSITION_OPENED,
    'PositionClosedEvent': ChainEventType.POSITION_CLOSED,
    'PositionLiquidatedEvent': ChainEventType.POSITION_LIQUIDATED,
};

// 所有事件类型映射（用于日志记录，但不主动处理）
const ALL_EVENT_TYPE_MAP: Record<string, ChainEventType> = {
    ...CORE_EVENT_TYPE_MAP,
    'DepositEvent': ChainEventType.DEPOSIT,
    'WithdrawEvent': ChainEventType.WITHDRAW,
    'FundingPaidEvent': ChainEventType.FUNDING_PAID,
    'PriceUpdatedEvent': ChainEventType.PRICE_UPDATED,
    'ConfigUpdatedEvent': ChainEventType.CONFIG_UPDATED,
    'PauseEvent': ChainEventType.PAUSE,
};

// ========== 索引器查询 ==========

/**
 * 从索引器获取事件
 */
async function fetchEventsFromIndexer(
    accountAddress: string,
    startVersion: bigint,
    limit: number = 100
): Promise<IndexerEvent[]> {
    const query = `
        query GetEvents($accountAddress: String!, $startVersion: bigint!, $limit: Int!) {
            events(
                where: {
                    account_address: { _eq: $accountAddress }
                    transaction_version: { _gt: $startVersion }
                }
                order_by: [
                    { transaction_version: asc },
                    { event_index: asc }
                ]
                limit: $limit
            ) {
                type
                data
                transaction_version
                transaction_block_height
                sequence_number
            }
        }
    `;

    try {
        const response = await fetch(config.CHAIN_INDEXER_URL, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                query,
                variables: {
                    accountAddress,
                    startVersion: startVersion.toString(),
                    limit,
                },
            }),
        });

        if (!response.ok) {
            throw new Error(`Indexer request failed: ${response.status}`);
        }

        const result = await response.json() as {
            data?: { events: IndexerEvent[] };
            errors?: Array<{ message: string }>;
        };

        if (result.errors?.length) {
            throw new Error(`GraphQL errors: ${result.errors.map(e => e.message).join(', ')}`);
        }

        return result.data?.events ?? [];
    } catch (error) {
        logger.error({ error, accountAddress, startVersion }, 'Failed to fetch events from indexer');
        throw error;
    }
}

// ========== 事件处理器 ==========

/**
 * 处理开仓事件
 */
async function handlePositionOpened(
    eventData: PositionOpenedEventData,
    txVersion: bigint,
    blockHeight: bigint
): Promise<void> {
    const marketId = parseInt(eventData.market_id);
    const positionId = BigInt(eventData.position_id);
    const chainId = encodePositionKey(marketId, positionId);

    logger.info({
        marketId,
        positionId: positionId.toString(),
        chainId: chainId.toString(),
        trader: eventData.trader,
        isLong: eventData.is_long,
    }, 'Processing PositionOpenedEvent');

    // 检查仓位是否已存在
    const existing = await prisma.position.findUnique({
        where: { chainId },
    });

    if (existing) {
        logger.debug({ chainId: chainId.toString() }, 'Position already exists, skipping');
        return;
    }

    // 确保用户存在
    await prisma.user.upsert({
        where: { address: eventData.trader },
        create: { address: eventData.trader },
        update: {},
    });

    // 创建仓位
    await prisma.position.create({
        data: {
            chainId,
            userAddr: eventData.trader,
            marketId,
            isLong: eventData.is_long,
            margin: BigInt(eventData.margin),
            leverage: BigInt(eventData.leverage),
            notional: BigInt(eventData.notional),
            entryPrice: BigInt(eventData.entry_price),
            feesPaid: BigInt(eventData.fee),
            fundingPaid: 0n,
            status: PositionStatus.OPEN,
            openedAt: new Date(),
        },
    });

    logger.info({ chainId: chainId.toString(), trader: eventData.trader }, 'Position created from chain event');
}

/**
 * 处理平仓事件
 */
async function handlePositionClosed(
    eventData: PositionClosedEventData,
    txVersion: bigint,
    blockHeight: bigint
): Promise<void> {
    const marketId = parseInt(eventData.market_id);
    const positionId = BigInt(eventData.position_id);
    const chainId = encodePositionKey(marketId, positionId);

    logger.info({
        marketId,
        positionId: positionId.toString(),
        chainId: chainId.toString(),
        trader: eventData.trader,
        pnl: eventData.pnl,
        isProfit: eventData.is_profit,
    }, 'Processing PositionClosedEvent');

    // 更新仓位状态
    const result = await prisma.position.updateMany({
        where: { chainId },
        data: {
            status: PositionStatus.CLOSED,
            closedAt: new Date(),
        },
    });

    if (result.count === 0) {
        // 仓位不存在，可能是从其他渠道开的仓，记录警告但不失败
        logger.warn({ chainId: chainId.toString() }, 'Position not found for close event, may have been opened externally');
    } else {
        logger.info({ chainId: chainId.toString() }, 'Position closed from chain event');
    }
}

/**
 * 处理清算事件
 */
async function handlePositionLiquidated(
    eventData: PositionLiquidatedEventData,
    txVersion: bigint,
    blockHeight: bigint
): Promise<void> {
    const marketId = parseInt(eventData.market_id);
    const positionId = BigInt(eventData.position_id);
    const chainId = encodePositionKey(marketId, positionId);

    logger.info({
        marketId,
        positionId: positionId.toString(),
        chainId: chainId.toString(),
        trader: eventData.trader,
        liquidator: eventData.liquidator,
    }, 'Processing PositionLiquidatedEvent');

    // 查找仓位
    const position = await prisma.position.findUnique({
        where: { chainId },
    });

    // 使用事务更新仓位状态并记录清算日志
    await prisma.$transaction(async (tx) => {
        // 更新仓位状态
        if (position) {
            await tx.position.update({
                where: { chainId },
                data: {
                    status: PositionStatus.LIQUIDATED,
                    closedAt: new Date(),
                },
            });

            // 记录清算日志
            await tx.liquidationLog.create({
                data: {
                    positionId: position.id,
                    marketId,
                    traderAddr: eventData.trader,
                    liquidatorAddr: eventData.liquidator,
                    liquidationPrice: BigInt(eventData.liquidation_price),
                    rewardToLiquidator: BigInt(eventData.reward_to_liquidator),
                    valueToTrader: BigInt(eventData.value_to_trader),
                },
            });

            logger.info({ chainId: chainId.toString() }, 'Position liquidated from chain event');
        } else {
            logger.warn({ chainId: chainId.toString() }, 'Position not found for liquidation event');
        }
    });
}

// ========== 事件路由 ==========

/**
 * 处理单个事件
 * 只处理核心交易事件：PositionOpened, PositionClosed, PositionLiquidated
 */
async function processEvent(event: IndexerEvent): Promise<boolean> {
    // 提取事件名称
    const eventName = event.type.split('::').pop();
    if (!eventName) {
        logger.warn({ type: event.type }, 'Unknown event type format');
        return false;
    }

    // 检查是否为核心交易事件
    const coreEventType = CORE_EVENT_TYPE_MAP[eventName];

    // 非核心事件（如 Deposit, Withdraw, PriceUpdated 等）直接跳过
    if (!coreEventType) {
        // 检查是否为已知的非核心事件（用于调试）
        const knownType = ALL_EVENT_TYPE_MAP[eventName];
        if (knownType) {
            logger.debug({ eventName, type: knownType }, 'Skipping non-core event');
        }
        return true; // 跳过但不视为失败
    }

    try {
        switch (coreEventType) {
            case ChainEventType.POSITION_OPENED:
                await handlePositionOpened(
                    event.data as PositionOpenedEventData,
                    BigInt(event.transaction_version),
                    BigInt(event.transaction_block_height)
                );
                break;

            case ChainEventType.POSITION_CLOSED:
                await handlePositionClosed(
                    event.data as PositionClosedEventData,
                    BigInt(event.transaction_version),
                    BigInt(event.transaction_block_height)
                );
                break;

            case ChainEventType.POSITION_LIQUIDATED:
                await handlePositionLiquidated(
                    event.data as PositionLiquidatedEventData,
                    BigInt(event.transaction_version),
                    BigInt(event.transaction_block_height)
                );
                break;
        }

        // 只记录核心交易事件到 ChainEvent 表
        await prisma.chainEvent.create({
            data: {
                type: coreEventType,
                txHash: '', // 索引器不返回 txHash，可后续补充
                txVersion: BigInt(event.transaction_version),
                blockHeight: BigInt(event.transaction_block_height),
                data: event.data as Prisma.JsonObject,
            },
        });

        logger.info({
            eventType: coreEventType,
            txVersion: event.transaction_version,
        }, 'Core trading event processed');

        return true;
    } catch (error) {
        logger.error({ error, event }, 'Failed to process event');

        // 记录失败事件
        await prisma.failedEvent.upsert({
            where: {
                txVersion_eventIndex: {
                    txVersion: BigInt(event.transaction_version),
                    eventIndex: event.sequence_number ?? 0,
                },
            },
            create: {
                txVersion: BigInt(event.transaction_version),
                eventIndex: event.sequence_number ?? 0,
                eventType: event.type,
                eventData: event.data as Prisma.JsonObject,
                errorMessage: error instanceof Error ? error.message : String(error),
                retryCount: 1,
                lastRetryAt: new Date(),
            },
            update: {
                retryCount: { increment: 1 },
                lastRetryAt: new Date(),
                errorMessage: error instanceof Error ? error.message : String(error),
            },
        });

        return false;
    }
}

// ========== 同步逻辑 ==========

/**
 * 获取或创建游标
 */
async function getOrCreateCursor() {
    return prisma.chainEventCursor.upsert({
        where: { id: 'main' },
        create: { id: 'main', lastBlock: 0n, lastTxVersion: 0n, lastEventIndex: 0 },
        update: {},
    });
}

/**
 * 更新游标
 */
async function updateCursor(txVersion: bigint, blockHeight: bigint) {
    await prisma.chainEventCursor.update({
        where: { id: 'main' },
        data: {
            lastTxVersion: txVersion,
            lastBlock: blockHeight,
        },
    });
}

/**
 * 执行一次同步
 */
export async function runEventSync(): Promise<{ processed: number; failed: number }> {
    const moduleAddress = config.MODULE_ADDRESS;
    const cursor = await getOrCreateCursor();

    logger.debug({ lastTxVersion: cursor.lastTxVersion.toString() }, 'Starting event sync');

    // 获取事件
    const events = await fetchEventsFromIndexer(moduleAddress, cursor.lastTxVersion, 100);

    if (events.length === 0) {
        logger.debug('No new events to process');
        return { processed: 0, failed: 0 };
    }

    logger.info({ count: events.length, startVersion: cursor.lastTxVersion.toString() }, 'Fetched events from indexer');

    let processed = 0;
    let failed = 0;
    let lastTxVersion = cursor.lastTxVersion;
    let lastBlockHeight = cursor.lastBlock;

    for (const event of events) {
        const success = await processEvent(event);
        if (success) {
            processed++;
        } else {
            failed++;
        }

        // 更新游标位置
        lastTxVersion = BigInt(event.transaction_version);
        lastBlockHeight = BigInt(event.transaction_block_height);
    }

    // 保存游标
    await updateCursor(lastTxVersion, lastBlockHeight);

    logger.info({ processed, failed, lastTxVersion: lastTxVersion.toString() }, 'Event sync cycle completed');

    return { processed, failed };
}

// ========== 主循环控制 ==========

let isRunning = false;
let timeoutId: ReturnType<typeof setTimeout> | null = null;
let isProcessing = false;

const SYNC_INTERVAL = 5000; // 5秒同步一次

/**
 * 启动事件同步器
 */
export function startEventSyncer(): void {
    if (isRunning) {
        logger.warn('Event syncer is already running');
        return;
    }

    isRunning = true;
    logger.info({ interval: SYNC_INTERVAL, moduleAddress: config.MODULE_ADDRESS }, 'Starting event syncer');

    const scheduleNext = () => {
        if (!isRunning) return;

        timeoutId = setTimeout(async () => {
            if (isProcessing) {
                logger.debug('Previous sync still running, skipping this cycle');
                scheduleNext();
                return;
            }

            isProcessing = true;
            try {
                await runEventSync();
            } catch (error) {
                logger.error({ error }, 'Event sync failed');
            } finally {
                isProcessing = false;
                scheduleNext();
            }
        }, SYNC_INTERVAL);
    };

    // 立即执行一次
    (async () => {
        isProcessing = true;
        try {
            await runEventSync();
        } catch (error) {
            logger.error({ error }, 'Initial event sync failed');
        } finally {
            isProcessing = false;
            scheduleNext();
        }
    })();
}

/**
 * 停止事件同步器
 */
export function stopEventSyncer(): void {
    if (!isRunning) return;

    isRunning = false;
    if (timeoutId) {
        clearTimeout(timeoutId);
        timeoutId = null;
    }

    logger.info('Event syncer stopped');
}

/**
 * 检查同步器状态
 */
export function isEventSyncerRunning(): boolean {
    return isRunning;
}

/**
 * 检查是否正在处理
 */
export function isEventSyncerProcessing(): boolean {
    return isProcessing;
}
