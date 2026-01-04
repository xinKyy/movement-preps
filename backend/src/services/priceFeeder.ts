/**
 * 价格喂价器服务
 * 周期性从 Binance 拉取价格，更新链上 Oracle
 */
import { config } from '../config';
import { priceFeederLogger as logger } from '../lib/logger';
import prisma from '../db/client';
import {
    getAdminAccount,
    updatePrice as updateChainPrice,
    getOraclePrice,
    toFixedPoint,
    fromFixedPoint,
} from '../lib/chain';

// ========== Binance API ==========

interface BinancePrice {
    symbol: string;
    price: string;
}

/**
 * 从 Binance 获取价格
 */
async function fetchBinancePrice(symbol: string): Promise<number | null> {
    try {
        const url = `${config.BINANCE_API_URL}/api/v3/ticker/price?symbol=${symbol}`;
        const response = await fetch(url);

        if (!response.ok) {
            logger.error({ status: response.status, symbol }, 'Binance API error');
            return null;
        }

        const data: BinancePrice = await response.json();
        return parseFloat(data.price);
    } catch (error) {
        logger.error({ error, symbol }, 'Failed to fetch Binance price');
        return null;
    }
}

/**
 * 批量获取价格
 */
async function fetchBinancePrices(symbols: string[]): Promise<Map<string, number>> {
    const prices = new Map<string, number>();

    try {
        const url = `${config.BINANCE_API_URL}/api/v3/ticker/price`;
        const response = await fetch(url);

        if (!response.ok) {
            logger.error({ status: response.status }, 'Binance API error');
            return prices;
        }

        const data: BinancePrice[] = await response.json();

        for (const item of data) {
            if (symbols.includes(item.symbol)) {
                prices.set(item.symbol, parseFloat(item.price));
            }
        }
    } catch (error) {
        logger.error({ error }, 'Failed to fetch Binance prices');
    }

    return prices;
}

// ========== 市场符号映射 ==========

// 将市场符号转换为 Binance 交易对
const MARKET_TO_BINANCE: Record<string, string> = {
    'BTC/USDT': 'BTCUSDT',
    'ETH/USDT': 'ETHUSDT',
    'SOL/USDT': 'SOLUSDT',
    'MOVE/USDT': 'MOVEUSDT',
    'ARB/USDT': 'ARBUSDT',
    'AVAX/USDT': 'AVAXUSDT',
    'DOGE/USDT': 'DOGEUSDT',
    'XRP/USDT': 'XRPUSDT',
    'ADA/USDT': 'ADAUSDT',
    'DOT/USDT': 'DOTUSDT',
    'LINK/USDT': 'LINKUSDT',
    'MATIC/USDT': 'MATICUSDT',
    'UNI/USDT': 'UNIUSDT',
    'ATOM/USDT': 'ATOMUSDT',
    'LTC/USDT': 'LTCUSDT',
    'APT/USDT': 'APTUSDT',
    'OP/USDT': 'OPUSDT',
    'SUI/USDT': 'SUIUSDT',
};

// ========== 价格更新逻辑 ==========

interface MarketPrice {
    marketId: number;
    symbol: string;
    binanceSymbol: string;
    lastPrice: bigint | null;
    lastUpdate: Date | null;
}

/**
 * 获取需要更新的市场
 */
async function getMarketsToUpdate(): Promise<MarketPrice[]> {
    const markets = await prisma.market.findMany({
        where: { isActive: true },
        include: {
            priceFeeds: {
                orderBy: { timestamp: 'desc' },
                take: 1,
            },
        },
    });

    return markets
        .map((m) => ({
            marketId: m.id,
            symbol: m.symbol,
            binanceSymbol: MARKET_TO_BINANCE[m.symbol] ?? m.symbol.replace('/', ''),
            lastPrice: m.priceFeeds[0]?.price ?? null,
            lastUpdate: m.priceFeeds[0]?.timestamp ?? null,
        }))
        .filter((m) => m.binanceSymbol); // 只处理有映射的市场
}

/**
 * 检查价格是否需要更新
 */
function shouldUpdatePrice(
    lastPrice: bigint | null,
    newPrice: number,
    threshold: number
): boolean {
    if (lastPrice === null) return true;

    const lastPriceNum = fromFixedPoint(lastPrice);
    const deviation = Math.abs(newPrice - lastPriceNum) / lastPriceNum;

    return deviation >= threshold;
}

/**
 * 更新单个市场价格
 */
async function updateMarketPrice(
    market: MarketPrice,
    price: number,
    adminAccount: ReturnType<typeof getAdminAccount>
): Promise<boolean> {
    const priceBigInt = toFixedPoint(price);

    try {
        // 写入数据库
        await prisma.priceFeed.create({
            data: {
                marketId: market.marketId,
                price: priceBigInt,
                source: 'binance',
                timestamp: new Date(),
            },
        });

        logger.info(
            { marketId: market.marketId, symbol: market.symbol, price },
            'Price saved to database'
        );

        // 更新链上 Oracle (如果有管理员账户)
        if (adminAccount) {
            try {
                const txResult = await updateChainPrice(
                    adminAccount,
                    config.ORACLE_ADDRESS,
                    market.marketId,
                    priceBigInt
                );

                logger.info(
                    {
                        marketId: market.marketId,
                        symbol: market.symbol,
                        price,
                        txHash: txResult.hash,
                    },
                    'Price updated on chain'
                );
            } catch (chainError) {
                logger.error(
                    { error: chainError, marketId: market.marketId },
                    'Failed to update price on chain'
                );
                // 链上更新失败不影响数据库记录
            }
        }

        return true;
    } catch (error) {
        logger.error({ error, marketId: market.marketId }, 'Failed to update market price');
        return false;
    }
}

// ========== 主循环 ==========

let isRunning = false;
let intervalId: Timer | null = null;

/**
 * 执行一次价格更新
 */
export async function runPriceUpdate(): Promise<void> {
    logger.debug('Starting price update cycle');

    const adminAccount = getAdminAccount();
    if (!adminAccount) {
        logger.warn('No admin account configured, will only save to database');
    }

    // 获取需要更新的市场
    const markets = await getMarketsToUpdate();
    if (markets.length === 0) {
        logger.debug('No markets to update');
        return;
    }

    logger.debug({ marketCount: markets.length }, 'Found markets to update');

    // 获取 Binance 价格
    const binanceSymbols = markets.map((m) => m.binanceSymbol);
    const prices = await fetchBinancePrices(binanceSymbols);

    if (prices.size === 0) {
        logger.warn('No prices fetched from Binance');
        return;
    }

    logger.debug({ priceCount: prices.size }, 'Fetched prices from Binance');

    // 更新每个市场
    let updatedCount = 0;
    let skippedCount = 0;

    for (const market of markets) {
        const price = prices.get(market.binanceSymbol);
        if (price === undefined) {
            logger.warn({ symbol: market.binanceSymbol }, 'Price not found');
            continue;
        }

        // 检查是否需要更新
        /*
        if (!shouldUpdatePrice(market.lastPrice, price, config.PRICE_DEVIATION_THRESHOLD)) {
            logger.debug(
                { marketId: market.marketId, symbol: market.symbol, price },
                'Price unchanged, skipping'
            );
            skippedCount++;
            continue;
        }
            */

        // 更新价格
        const success = await updateMarketPrice(market, price, adminAccount);
        if (success) {
            updatedCount++;
        }
    }

    logger.info(
        { updated: updatedCount, skipped: skippedCount, total: markets.length },
        'Price update cycle completed'
    );
}

// 互斥标志，防止并发执行
let isProcessing = false;

/**
 * 启动价格喂价器
 * 使用递归 setTimeout 确保串行执行，避免并发问题
 */
export function startPriceFeeder(): void {
    if (isRunning) {
        logger.warn('Price feeder is already running');
        return;
    }

    isRunning = true;
    logger.info(
        { interval: config.PRICE_UPDATE_INTERVAL, threshold: config.PRICE_DEVIATION_THRESHOLD },
        'Starting price feeder'
    );

    // 使用递归 setTimeout 而非 setInterval，确保串行执行
    const scheduleNext = () => {
        if (!isRunning) return;

        intervalId = setTimeout(async () => {
            if (isProcessing) {
                logger.debug('Previous price update still running, skipping this cycle');
                scheduleNext();
                return;
            }

            isProcessing = true;
            try {
                await runPriceUpdate();
            } catch (error) {
                logger.error({ error }, 'Price update failed');
            } finally {
                isProcessing = false;
                scheduleNext();
            }
        }, config.PRICE_UPDATE_INTERVAL);
    };

    // 立即执行一次
    (async () => {
        isProcessing = true;
        try {
            await runPriceUpdate();
        } catch (error) {
            logger.error({ error }, 'Initial price update failed');
        } finally {
            isProcessing = false;
            scheduleNext();
        }
    })();
}

/**
 * 停止价格喂价器
 */
export function stopPriceFeeder(): void {
    if (!isRunning) {
        return;
    }

    isRunning = false;

    if (intervalId) {
        clearTimeout(intervalId);
        intervalId = null;
    }

    logger.info('Price feeder stopped');
}

/**
 * 检查喂价器状态
 */
export function isPriceFeederRunning(): boolean {
    return isRunning;
}

/**
 * 检查是否正在处理
 */
export function isPriceFeederProcessing(): boolean {
    return isProcessing;
}

