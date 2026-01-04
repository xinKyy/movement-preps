/**
 * 链上事件监听服务
 * 监听链上事件，同步到数据库
 */
import { config } from '../config';
import { chainLogger as logger } from '../lib/logger';
import prisma from '../db/client';

// ========== 事件类型定义 (与合约 events.move 保持一致) ==========

interface PositionOpenedEvent {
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

interface PositionClosedEvent {
  market_id: string;
  trader: string;
  position_id: string;
  exit_price: string;
  payout: string;
  pnl: string;
  is_profit: boolean;
}

interface PositionLiquidatedEvent {
  market_id: string;
  trader: string;
  liquidator: string;
  position_id: string;
  liquidation_price: string;
  reward_to_liquidator: string;
  value_to_trader: string;  // 合约已从 value_to_vault 改为 value_to_trader
}

interface DepositEvent {
  market_id: string;
  lp: string;
  amount: string;
  shares_minted: string;
  vault_value: string;
  total_shares: string;
}

interface WithdrawEvent {
  market_id: string;
  lp: string;
  shares: string;
  amount: string;
  vault_value: string;
  total_shares: string;
}

interface FundingPaidEvent {
  market_id: string;
  trader: string;
  position_id: string;
  funding_rate: string;
  funding_amount: string;
  is_long: boolean;
}

interface PriceUpdatedEvent {
  market_id: string;
  price: string;
  timestamp: string;
  source: string;
}

interface ConfigUpdatedEvent {
  admin: string;
  field: string; // vector<u8> 会被序列化为 hex string
  old_value: string;
  new_value: string;
}

interface PauseEvent {
  admin: string;
  is_paused: boolean;
}

// Indexer 返回的事件结构
// 注意：GraphQL 的 bigint 类型会返回字符串
interface IndexerEvent {
  type: string;
  data: Record<string, unknown>;
  transaction_version: number | string;
  transaction_block_height: number | string;
  event_index: number | string;  // GraphQL bigint 返回字符串
  sequence_number: number | string;
  account_address: string;
  creation_number?: number | string;  // GUID creation_num，可用于解析 market_id
  transaction_hash?: string;
}

// 事件游标 (version, event_index) 组合，确保不遗漏同版本事件
interface EventCursor {
  txVersion: bigint;
  eventIndex: number;
}

// ========== 市场 ID 解析 ==========

/**
 * 从事件类型或事件数据中解析 market_id
 * 返回 null 表示无法解析，应跳过该事件
 */
function parseMarketId(eventType: string, eventData: Record<string, unknown>): number | null {
  // 1. 首先尝试从事件数据中获取 market_id
  if (eventData.market_id !== undefined) {
    const marketId = Number(eventData.market_id);
    if (!isNaN(marketId) && marketId >= 0) {
      return marketId;
    }
  }

  // 2. 尝试从事件类型中解析 (如果事件类型包含市场信息)
  const typeMatch = eventType.match(/<(\d+)>/);
  if (typeMatch) {
    return parseInt(typeMatch[1], 10);
  }

  // 3. 尝试从 guid 或其他字段解析
  if (eventData.guid && typeof eventData.guid === 'object') {
    const guid = eventData.guid as Record<string, unknown>;
    if (guid.creation_num !== undefined) {
      const creationNum = Number(guid.creation_num);
      if (!isNaN(creationNum)) {
        return creationNum;
      }
    }
  }

  return null;
}

// ========== 事件处理器 ==========

/**
 * 处理 PositionOpened 事件
 */
async function handlePositionOpened(
  event: PositionOpenedEvent,
  marketId: number,
  txHash: string,
  txVersion: bigint,
  blockHeight: bigint
): Promise<void> {
  const chainId = (BigInt(marketId) << 32n) | BigInt(event.position_id);

  await prisma.user.upsert({
    where: { address: event.trader },
    create: { address: event.trader },
    update: {},
  });

  await prisma.position.upsert({
    where: { chainId },
    create: {
      chainId,
      userAddr: event.trader,
      marketId,
      isLong: event.is_long,
      margin: BigInt(event.margin),
      leverage: BigInt(event.leverage),
      notional: BigInt(event.notional),
      entryPrice: BigInt(event.entry_price),
      feesPaid: BigInt(event.fee),
      status: 'OPEN',
    },
    update: {
      isLong: event.is_long,
      margin: BigInt(event.margin),
      leverage: BigInt(event.leverage),
      notional: BigInt(event.notional),
      entryPrice: BigInt(event.entry_price),
      feesPaid: BigInt(event.fee),
      status: 'OPEN',
    },
  });

  await prisma.chainEvent.create({
    data: {
      type: 'POSITION_OPENED',
      txHash,
      txVersion,
      blockHeight,
      data: JSON.parse(JSON.stringify({ ...event, market_id: marketId })),
    },
  });

  logger.info({ trader: event.trader, positionId: event.position_id, marketId, txHash }, 'Position opened');
}

/**
 * 处理 PositionClosed 事件
 */
async function handlePositionClosed(
  event: PositionClosedEvent,
  marketId: number,
  txHash: string,
  txVersion: bigint,
  blockHeight: bigint
): Promise<void> {
  const chainId = (BigInt(marketId) << 32n) | BigInt(event.position_id);

  await prisma.position.updateMany({
    where: { chainId },
    data: {
      status: 'CLOSED',
      closedAt: new Date(),
    },
  });

  await prisma.chainEvent.create({
    data: {
      type: 'POSITION_CLOSED',
      txHash,
      txVersion,
      blockHeight,
      data: JSON.parse(JSON.stringify({ ...event, market_id: marketId })),
    },
  });

  logger.info({
    trader: event.trader,
    positionId: event.position_id,
    marketId,
    exitPrice: event.exit_price,
    pnl: event.pnl,
    isProfit: event.is_profit,
    payout: event.payout,
    txHash,
  }, 'Position closed');
}

/**
 * 处理 PositionLiquidated 事件
 * 
 * 使用 upsert 实现幂等更新：
 * - 如果手动清算接口已经创建了占位日志（通过 txHash 匹配），则更新完整数据
 * - 如果是自动清算或首次收到事件，则创建新日志
 */
async function handlePositionLiquidated(
  event: PositionLiquidatedEvent,
  marketId: number,
  txHash: string,
  txVersion: bigint,
  blockHeight: bigint
): Promise<void> {
  const chainId = (BigInt(marketId) << 32n) | BigInt(event.position_id);

  const position = await prisma.position.findUnique({
    where: { chainId },
  });

  if (position) {
    // 使用 txHash 作为幂等键，避免重复创建
    // 先查找是否已存在该 txHash 的日志（可能由手动清算接口创建）
    const existingLog = await prisma.liquidationLog.findFirst({
      where: { txHash },
    });

    if (existingLog) {
      // 更新已有日志，填充完整数据
      await prisma.liquidationLog.update({
        where: { id: existingLog.id },
        data: {
          liquidatorAddr: event.liquidator,
          liquidationPrice: BigInt(event.liquidation_price),
          rewardToLiquidator: BigInt(event.reward_to_liquidator),
          valueToTrader: BigInt(event.value_to_trader),
        },
      });
      logger.debug({ txHash }, 'Updated existing liquidation log with chain data');
    } else {
      // 创建新日志
      await prisma.liquidationLog.create({
        data: {
          positionId: position.id,
          marketId,
          traderAddr: event.trader,
          liquidatorAddr: event.liquidator,
          liquidationPrice: BigInt(event.liquidation_price),
          rewardToLiquidator: BigInt(event.reward_to_liquidator),
          valueToTrader: BigInt(event.value_to_trader),
          txHash,
        },
      });
    }

    await prisma.position.update({
      where: { id: position.id },
      data: {
        status: 'LIQUIDATED',
        closedAt: new Date(),
      },
    });
  }

  await prisma.chainEvent.create({
    data: {
      type: 'POSITION_LIQUIDATED',
      txHash,
      txVersion,
      blockHeight,
      data: JSON.parse(JSON.stringify({ ...event, market_id: marketId })),
    },
  });

  logger.info(
    { trader: event.trader, liquidator: event.liquidator, positionId: event.position_id, marketId, txHash },
    'Position liquidated'
  );
}

/**
 * 处理 PriceUpdated 事件
 */
async function handlePriceUpdated(
  event: PriceUpdatedEvent,
  marketId: number,
  txHash: string,
  txVersion: bigint,
  blockHeight: bigint
): Promise<void> {
  const market = await prisma.market.findUnique({ where: { id: marketId } });
  if (!market) {
    logger.warn({ marketId, txHash }, 'Price update for unknown market, skipping');
    return;
  }

  await prisma.priceFeed.create({
    data: {
      marketId,
      price: BigInt(event.price),
      source: event.source,
      timestamp: new Date(Number(event.timestamp) / 1000),
    },
  });

  await prisma.chainEvent.create({
    data: {
      type: 'PRICE_UPDATED',
      txHash,
      txVersion,
      blockHeight,
      data: JSON.parse(JSON.stringify({ ...event, market_id: marketId })),
    },
  });

  logger.debug({ marketId, price: event.price, txHash }, 'Price updated');
}

/**
 * 处理 Deposit 事件 - LP 存入资金到 Vault
 */
async function handleDeposit(
  event: DepositEvent,
  marketId: number,
  txHash: string,
  txVersion: bigint,
  blockHeight: bigint
): Promise<void> {
  // 确保用户存在
  await prisma.user.upsert({
    where: { address: event.lp },
    create: { address: event.lp },
    update: {},
  });

  await prisma.chainEvent.create({
    data: {
      type: 'DEPOSIT',
      txHash,
      txVersion,
      blockHeight,
      data: JSON.parse(JSON.stringify({ ...event, market_id: marketId })),
    },
  });

  logger.info({
    lp: event.lp,
    marketId,
    amount: event.amount,
    sharesMinted: event.shares_minted,
    txHash,
  }, 'LP deposited to vault');
}

/**
 * 处理 Withdraw 事件 - LP 从 Vault 提取资金
 */
async function handleWithdraw(
  event: WithdrawEvent,
  marketId: number,
  txHash: string,
  txVersion: bigint,
  blockHeight: bigint
): Promise<void> {
  await prisma.chainEvent.create({
    data: {
      type: 'WITHDRAW',
      txHash,
      txVersion,
      blockHeight,
      data: JSON.parse(JSON.stringify({ ...event, market_id: marketId })),
    },
  });

  logger.info({
    lp: event.lp,
    marketId,
    shares: event.shares,
    amount: event.amount,
    txHash,
  }, 'LP withdrew from vault');
}

/**
 * 处理 FundingPaid 事件 - 资金费率支付
 */
async function handleFundingPaid(
  event: FundingPaidEvent,
  marketId: number,
  txHash: string,
  txVersion: bigint,
  blockHeight: bigint
): Promise<void> {
  const chainId = (BigInt(marketId) << 32n) | BigInt(event.position_id);

  // 更新持仓的 fundingPaid 累计值
  const position = await prisma.position.findUnique({
    where: { chainId },
  });

  if (position) {
    await prisma.position.update({
      where: { id: position.id },
      data: {
        fundingPaid: position.fundingPaid + BigInt(event.funding_amount),
      },
    });
  }

  await prisma.chainEvent.create({
    data: {
      type: 'FUNDING_PAID',
      txHash,
      txVersion,
      blockHeight,
      data: JSON.parse(JSON.stringify({ ...event, market_id: marketId })),
    },
  });

  logger.debug({
    trader: event.trader,
    positionId: event.position_id,
    marketId,
    fundingRate: event.funding_rate,
    fundingAmount: event.funding_amount,
    isLong: event.is_long,
    txHash,
  }, 'Funding paid');
}

// ========== Indexer GraphQL 查询 ==========

const MODULE_ADDR = config.MODULE_ADDRESS;

/**
 * 从 Indexer 获取事件
 * 使用 (transaction_version, event_index) 组合游标，确保不遗漏同版本事件
 * 按 transaction_version asc, event_index asc 排序
 */
async function fetchEventsFromIndexer(
  minTxVersion: bigint,
  minEventIndex: number = 0,
  limit: number = 100
): Promise<IndexerEvent[]> {
  // 使用复合条件：version > minVersion OR (version == minVersion AND event_index > minEventIndex)
  // 注意：event_index 在 Hasura/Movement Indexer 中是 bigint 类型
  const query = `
    query GetEvents($accountAddress: String!, $minTxVersion: bigint!, $minEventIndex: bigint!, $limit: Int!) {
      events(
        where: {
          account_address: { _eq: $accountAddress }
          _or: [
            { transaction_version: { _gt: $minTxVersion } },
            {
              _and: [
                { transaction_version: { _eq: $minTxVersion } },
                { event_index: { _gt: $minEventIndex } }
              ]
            }
          ]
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
        event_index
        sequence_number
        account_address
        creation_number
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
          accountAddress: MODULE_ADDR,
          minTxVersion: minTxVersion.toString(),
          minEventIndex: minEventIndex.toString(),  // bigint 类型需要字符串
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

    if (result.errors && result.errors.length > 0) {
      const errorMsg = result.errors.map(e => e.message).join('; ');
      throw new Error(`Indexer query error: ${errorMsg}`);
    }

    return result.data?.events ?? [];
  } catch (error) {
    // 详细记录错误信息
    const errorInfo = error instanceof Error 
      ? { message: error.message, stack: error.stack }
      : { raw: String(error) };
    logger.error({ error: errorInfo, minTxVersion: minTxVersion.toString(), minEventIndex }, 'Failed to fetch events from indexer');
    throw error; // 重新抛出，让调用者处理
  }
}

/**
 * 获取交易的真实 hash
 */
async function fetchTransactionHash(txVersion: number): Promise<string | null> {
  try {
    const query = `
      query GetTxHash($txVersion: bigint!) {
        transactions(where: { version: { _eq: $txVersion } }) {
          hash
        }
      }
    `;

    const response = await fetch(config.CHAIN_INDEXER_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        query,
        variables: { txVersion: txVersion.toString() },
      }),
    });

    if (!response.ok) return null;

    const result = await response.json() as { 
      data?: { transactions: Array<{ hash: string }> } 
    };

    return result.data?.transactions?.[0]?.hash ?? null;
  } catch {
    return null;
  }
}

// ========== 事件处理主逻辑 ==========

/**
 * 处理单个事件
 * 返回 true 表示成功处理，false 表示需要跳过
 * 抛出异常表示处理失败
 */
async function processEvent(
  event: IndexerEvent,
  txHash: string
): Promise<boolean> {
  const txVersion = BigInt(event.transaction_version);
  const blockHeight = BigInt(event.transaction_block_height);
  const eventType = event.type;
  const eventData = event.data as Record<string, unknown>;

  // 解析 market_id
  // 注意：根据合约定义，只有 ConfigUpdatedEvent 和 PauseEvent 没有 market_id
  // 其他事件（包括 Deposit/Withdraw/FundingPaid）都有 market_id
  const marketId = parseMarketId(eventType, eventData);

  // 对于没有 market_id 的全局管理事件，仍需落表以便对账
  if (marketId === null) {
    // 判断是否是已知的无市场事件类型（只有全局管理事件没有 market_id）
    const isKnownNoMarketEvent = 
      eventType.includes('ConfigUpdatedEvent') ||
      eventType.includes('ConfigEvent') ||
      eventType.includes('PauseEvent') ||
      eventType.includes('PausedEvent');

    // 将无市场 ID 的事件落表（用于审计和对账）
    const chainEventType = mapEventTypeToChainEventType(eventType);
    
    await prisma.chainEvent.create({
      data: {
        type: chainEventType,
        txHash,
        txVersion,
        blockHeight,
        data: JSON.parse(JSON.stringify({ 
          ...eventData,
          original_type: eventType,
          market_id: null, // 明确标记无市场 ID
        })),
      },
    });

    if (isKnownNoMarketEvent) {
      logger.debug(
        { eventType, chainEventType, txVersion: txVersion.toString() },
        'Stored global config event for audit'
      );
    } else {
      logger.warn(
        { eventType, txVersion: txVersion.toString(), eventIndex: event.event_index },
        'Cannot parse market_id from event, stored raw data for audit'
      );
    }
    
    return true; // 事件已落表，视为成功处理
  }

  // 根据事件类型分发处理（有 market_id 的事件）
  if (eventType.includes('PositionOpenedEvent')) {
    await handlePositionOpened(
      eventData as unknown as PositionOpenedEvent,
      marketId,
      txHash,
      txVersion,
      blockHeight
    );
  } else if (eventType.includes('PositionClosedEvent')) {
    await handlePositionClosed(
      eventData as unknown as PositionClosedEvent,
      marketId,
      txHash,
      txVersion,
      blockHeight
    );
  } else if (eventType.includes('PositionLiquidatedEvent')) {
    await handlePositionLiquidated(
      eventData as unknown as PositionLiquidatedEvent,
      marketId,
      txHash,
      txVersion,
      blockHeight
    );
  } else if (eventType.includes('PriceUpdatedEvent')) {
    await handlePriceUpdated(
      eventData as unknown as PriceUpdatedEvent,
      marketId,
      txHash,
      txVersion,
      blockHeight
    );
  } else if (eventType.includes('DepositEvent')) {
    await handleDeposit(
      eventData as unknown as DepositEvent,
      marketId,
      txHash,
      txVersion,
      blockHeight
    );
  } else if (eventType.includes('WithdrawEvent')) {
    await handleWithdraw(
      eventData as unknown as WithdrawEvent,
      marketId,
      txHash,
      txVersion,
      blockHeight
    );
  } else if (eventType.includes('FundingPaidEvent')) {
    await handleFundingPaid(
      eventData as unknown as FundingPaidEvent,
      marketId,
      txHash,
      txVersion,
      blockHeight
    );
  } else {
    // 处理其他已知事件类型，将原始数据落表以便对账
    const chainEventType = mapEventTypeToChainEventType(eventType);
    
    await prisma.chainEvent.create({
      data: {
        type: chainEventType,
        txHash,
        txVersion,
        blockHeight,
        data: JSON.parse(JSON.stringify({ 
          ...eventData, 
          market_id: marketId,
          original_type: eventType,
        })),
      },
    });

    logger.debug(
      { eventType, chainEventType, marketId, txHash },
      'Stored unhandled event for audit'
    );
    
    // 返回 true 表示事件已处理（已落表），只是没有业务逻辑
    return true;
  }

  return true;
}

/**
 * 将链上事件类型映射到数据库枚举类型
 */
function mapEventTypeToChainEventType(eventType: string): 'POSITION_OPENED' | 'POSITION_CLOSED' | 'POSITION_LIQUIDATED' | 'DEPOSIT' | 'WITHDRAW' | 'FUNDING_PAID' | 'PRICE_UPDATED' | 'CONFIG_UPDATED' | 'PAUSE' {
  if (eventType.includes('DepositEvent')) return 'DEPOSIT';
  if (eventType.includes('WithdrawEvent')) return 'WITHDRAW';
  if (eventType.includes('FundingPaidEvent') || eventType.includes('FundingEvent')) return 'FUNDING_PAID';
  if (eventType.includes('ConfigUpdatedEvent') || eventType.includes('ConfigEvent')) return 'CONFIG_UPDATED';
  if (eventType.includes('PauseEvent') || eventType.includes('PausedEvent')) return 'PAUSE';
  
  // 对于完全未知的类型，使用 CONFIG_UPDATED 作为兜底（因为它是最通用的）
  // 实际数据中会包含 original_type 字段用于识别
  logger.warn({ eventType }, 'Unknown event type, storing as CONFIG_UPDATED');
  return 'CONFIG_UPDATED';
}

// ========== 失败事件处理 ==========

const MAX_RETRIES = 3;

/**
 * 检查事件是否应该被跳过（已在死信队列中且超过重试次数）
 */
async function shouldSkipEvent(txVersion: bigint, eventIndex: number): Promise<boolean> {
  const failedEvent = await prisma.failedEvent.findUnique({
    where: {
      txVersion_eventIndex: {
        txVersion,
        eventIndex,
      },
    },
  });

  // 如果已标记跳过，或者重试次数超过最大值，则跳过
  return failedEvent !== null && (failedEvent.isSkipped || failedEvent.retryCount >= failedEvent.maxRetries);
}

/**
 * 记录失败事件到死信队列
 */
async function recordFailedEvent(
  event: IndexerEvent,
  errorMessage: string
): Promise<{ shouldSkip: boolean; retryCount: number }> {
  const txVersion = BigInt(event.transaction_version);
  // event_index 从 GraphQL 返回时可能是字符串
  const eventIndex = typeof event.event_index === 'string' 
    ? parseInt(event.event_index, 10) 
    : event.event_index;

  const existing = await prisma.failedEvent.findUnique({
    where: {
      txVersion_eventIndex: {
        txVersion,
        eventIndex,
      },
    },
  });

  if (existing) {
    // 更新重试次数
    const updated = await prisma.failedEvent.update({
      where: { id: existing.id },
      data: {
        retryCount: existing.retryCount + 1,
        errorMessage,
        lastRetryAt: new Date(),
        // 如果超过最大重试次数，自动标记跳过
        isSkipped: existing.retryCount + 1 >= existing.maxRetries,
      },
    });

    return {
      shouldSkip: updated.isSkipped,
      retryCount: updated.retryCount,
    };
  } else {
    // 创建新的失败记录
    await prisma.failedEvent.create({
      data: {
        txVersion,
        eventIndex,
        eventType: event.type,
        eventData: event.data as object,
        errorMessage,
        retryCount: 1,
        maxRetries: MAX_RETRIES,
        lastRetryAt: new Date(),
      },
    });

    return {
      shouldSkip: false,
      retryCount: 1,
    };
  }
}

/**
 * 清除成功处理的失败事件记录
 * 使用 deleteMany 避免记录不存在时抛出错误
 */
async function clearFailedEvent(txVersion: bigint, eventIndex: number): Promise<void> {
  await prisma.failedEvent.deleteMany({
    where: {
      txVersion,
      eventIndex,
    },
  });
}

/**
 * 获取并处理新事件
 * 
 * 关键设计：
 * 1. 使用 (transaction_version, event_index) 组合游标，确保不遗漏同版本事件
 * 2. 分页获取所有事件直到耗尽
 * 3. 失败的事件记录到死信队列，超过重试次数后自动跳过
 * 4. 成功处理或跳过后都更新游标，避免卡死
 */
export async function pollEvents(): Promise<number> {
  // 获取当前游标
  let cursor = await prisma.chainEventCursor.findUnique({
    where: { id: 'main' },
  });

  if (!cursor) {
    cursor = await prisma.chainEventCursor.create({
      data: { id: 'main' },
    });
  }

  let currentVersion = cursor.lastTxVersion;
  let currentEventIndex = cursor.lastEventIndex;
  let currentBlockHeight = cursor.lastBlock;
  let totalProcessedCount = 0;
  let totalSkippedCount = 0;
  let totalFailedCount = 0;
  let hasMore = true;

  logger.debug(
    { startVersion: currentVersion.toString(), startEventIndex: currentEventIndex },
    'Polling events'
  );

  // 分页获取所有事件
  while (hasMore) {
    let events: IndexerEvent[];

    try {
      events = await fetchEventsFromIndexer(currentVersion, currentEventIndex, 100);
    } catch (error) {
      logger.error({ error }, 'Failed to fetch events, will retry next cycle');
      break;
    }

    if (events.length === 0) {
      hasMore = false;
      break;
    }

    logger.debug({ eventCount: events.length }, 'Fetched events batch from indexer');

    // 缓存交易 hash
    const txHashCache = new Map<number, string>();

    for (const event of events) {
      const txVersion = BigInt(event.transaction_version);
      // event_index 从 GraphQL 返回时可能是字符串（bigint 类型），需要转换为 number
      const eventIndex = typeof event.event_index === 'string' 
        ? parseInt(event.event_index, 10) 
        : event.event_index;
      const blockHeight = BigInt(event.transaction_block_height);

      // 检查是否应该跳过（已在死信队列中且超过重试次数）
      const shouldSkip = await shouldSkipEvent(txVersion, eventIndex);
      if (shouldSkip) {
        logger.warn(
          { txVersion: txVersion.toString(), eventIndex, eventType: event.type },
          'Skipping permanently failed event'
        );
        totalSkippedCount++;
        
        // 更新游标，跳过这个事件
        currentVersion = txVersion;
        currentEventIndex = eventIndex;
        currentBlockHeight = blockHeight;
        continue;
      }

      // 获取真实交易 hash
      const txVersionNum = typeof event.transaction_version === 'string' 
        ? parseInt(event.transaction_version, 10) 
        : event.transaction_version;
      let txHash: string | undefined = txHashCache.get(txVersionNum);
      if (!txHash) {
        txHash = event.transaction_hash ?? undefined;
        if (!txHash) {
          const fetchedHash = await fetchTransactionHash(txVersionNum);
          if (fetchedHash) {
            txHash = fetchedHash;
          }
        }
        if (!txHash) {
          txHash = `v${txVersionNum}`;
        }
        txHashCache.set(txVersionNum, txHash);
      }

      try {
        const processed = await processEvent(event, txHash);
        
        if (processed) {
          totalProcessedCount++;
          // 成功处理，清除可能存在的失败记录
          await clearFailedEvent(txVersion, eventIndex);
        } else {
          totalSkippedCount++;
        }

        // 更新游标位置
        currentVersion = txVersion;
        currentEventIndex = eventIndex;
        currentBlockHeight = blockHeight;
      } catch (handlerError) {
        const errorMessage = handlerError instanceof Error 
          ? handlerError.message 
          : String(handlerError);

        // 记录到死信队列
        const { shouldSkip: skipNow, retryCount } = await recordFailedEvent(event, errorMessage);

        logger.error(
          {
            error: handlerError,
            eventType: event.type,
            txVersion: event.transaction_version,
            eventIndex: event.event_index,
            retryCount,
            maxRetries: MAX_RETRIES,
            willSkip: skipNow,
          },
          skipNow 
            ? 'Event exceeded max retries, marking as skipped'
            : 'Event processing failed, will retry next cycle'
        );

        totalFailedCount++;

        if (skipNow) {
          // 超过重试次数，跳过这个事件继续处理
          currentVersion = txVersion;
          currentEventIndex = eventIndex;
          currentBlockHeight = blockHeight;
          totalSkippedCount++;
        } else {
          // 还有重试机会，停止整个轮询，把重试留到下一次调度
          // 先保存当前游标状态
          await prisma.chainEventCursor.update({
            where: { id: 'main' },
            data: {
              lastTxVersion: currentVersion,
              lastEventIndex: currentEventIndex,
              lastBlock: currentBlockHeight,
            },
          });

          if (totalProcessedCount > 0 || totalSkippedCount > 0 || totalFailedCount > 0) {
            logger.info(
              {
                processedCount: totalProcessedCount,
                skippedCount: totalSkippedCount,
                failedCount: totalFailedCount,
                currentVersion: currentVersion.toString(),
                currentEventIndex,
                currentBlockHeight: currentBlockHeight.toString(),
                stoppedForRetry: true,
              },
              'Events poll stopped for retry next cycle'
            );
          }

          // 直接返回，跳出所有循环
          return totalProcessedCount;
        }
      }
    }

    // 更新游标（包含区块高度、交易版本、事件索引）
    await prisma.chainEventCursor.update({
      where: { id: 'main' },
      data: {
        lastTxVersion: currentVersion,
        lastEventIndex: currentEventIndex,
        lastBlock: currentBlockHeight,
      },
    });

    // 如果本批次不满100条，说明没有更多事件了
    if (events.length < 100) {
      hasMore = false;
    }
  }

  if (totalProcessedCount > 0 || totalSkippedCount > 0 || totalFailedCount > 0) {
    logger.info(
      {
        processedCount: totalProcessedCount,
        skippedCount: totalSkippedCount,
        failedCount: totalFailedCount,
        currentVersion: currentVersion.toString(),
        currentEventIndex,
        currentBlockHeight: currentBlockHeight.toString(),
      },
      'Events poll completed'
    );
  }

  return totalProcessedCount;
}

// ========== 主循环 ==========

let isRunning = false;
let isProcessing = false; // 互斥标志，防止并发执行
let intervalId: Timer | null = null;

/**
 * 启动事件监听器
 */
export function startEventListener(pollInterval = 5000): void {
  if (isRunning) {
    logger.warn('Event listener is already running');
    return;
  }

  isRunning = true;
  logger.info({ pollInterval }, 'Starting event listener');

  // 使用递归 setTimeout 而非 setInterval，确保串行执行
  const scheduleNext = () => {
    if (!isRunning) return;

    intervalId = setTimeout(async () => {
      if (isProcessing) {
        logger.debug('Previous poll still running, skipping this cycle');
        scheduleNext();
        return;
      }

      isProcessing = true;
      try {
        await pollEvents();
      } catch (error) {
        logger.error({ error }, 'Event polling failed');
      } finally {
        isProcessing = false;
        scheduleNext();
      }
    }, pollInterval);
  };

  // 立即执行一次
  (async () => {
    isProcessing = true;
    try {
      await pollEvents();
    } catch (error) {
      logger.error({ error }, 'Initial event polling failed');
    } finally {
      isProcessing = false;
      scheduleNext();
    }
  })();
}

/**
 * 停止事件监听器
 */
export function stopEventListener(): void {
  if (!isRunning) {
    return;
  }

  isRunning = false;

  if (intervalId) {
    clearTimeout(intervalId);
    intervalId = null;
  }

  logger.info('Event listener stopped');
}
