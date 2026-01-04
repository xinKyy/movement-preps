/**
 * 数据库种子数据
 * 运行: bun run db:seed
 */
import prisma from '../src/db/client';

const PRECISION = 100_000_000n;

async function main() {
    console.log('Seeding database...');

    // 创建默认市场
    const markets = [
        {
            id: 0,
            symbol: 'BTC/USDT',
            baseAsset: 'BTC',
            quoteAsset: 'USDT',
            maxLeverage: 100n * PRECISION, // 100x
            initMr: PRECISION / 10n, // 10%
            maintMr: PRECISION / 16n, // 6.25%
            feeRate: PRECISION / 1000n, // 0.1%
            liqRewardRate: PRECISION / 20n, // 5%
            settlementTokenId: 0,
        },
        {
            id: 1,
            symbol: 'ETH/USDT',
            baseAsset: 'ETH',
            quoteAsset: 'USDT',
            maxLeverage: 100n * PRECISION, // 100x
            initMr: PRECISION / 10n,
            maintMr: PRECISION / 16n,
            feeRate: PRECISION / 1000n,
            liqRewardRate: PRECISION / 20n,
            settlementTokenId: 0,
        },
        {
            id: 2,
            symbol: 'SOL/USDT',
            baseAsset: 'SOL',
            quoteAsset: 'USDT',
            maxLeverage: 100n * PRECISION, // 100x
            initMr: PRECISION / 10n,
            maintMr: PRECISION / 16n,
            feeRate: PRECISION / 1000n,
            liqRewardRate: PRECISION / 20n,
            settlementTokenId: 0,
        },
        {
            id: 3,
            symbol: 'MOVE/USDT',
            baseAsset: 'MOVE',
            quoteAsset: 'USDT',
            maxLeverage: 100n * PRECISION, // 100x
            initMr: PRECISION / 10n,
            maintMr: PRECISION / 16n,
            feeRate: PRECISION / 1000n,
            liqRewardRate: PRECISION / 20n,
            settlementTokenId: 0,
        },
        {
            id: 4,
            symbol: 'ARB/USDT',
            baseAsset: 'ARB',
            quoteAsset: 'USDT',
            maxLeverage: 100n * PRECISION, // 100x
            initMr: PRECISION / 10n,
            maintMr: PRECISION / 16n,
            feeRate: PRECISION / 1000n,
            liqRewardRate: PRECISION / 20n,
            settlementTokenId: 0,
        }
    ];

    for (const market of markets) {
        await prisma.market.upsert({
            where: { id: market.id },
            update: market,
            create: market,
        });
        console.log(`Created/updated market: ${market.symbol}`);
    }

    // 创建初始事件游标
    await prisma.chainEventCursor.upsert({
        where: { id: 'main' },
        update: {},
        create: { id: 'main' },
    });
    console.log('Created chain event cursor');

    // 创建初始价格数据 (mock)
    const initialPrices = [
        { marketId: 0, price: 100000n * PRECISION, source: 'seed' }, // BTC ~$100,000
        { marketId: 1, price: 3500n * PRECISION, source: 'seed' }, // ETH ~$3,500
        { marketId: 2, price: 200n * PRECISION, source: 'seed' }, // SOL ~$200
        { marketId: 3, price: 1n * PRECISION, source: 'seed' }, // MOVE ~$1
        { marketId: 4, price: 1n * PRECISION, source: 'seed' }, // ARB ~$1
    ];

    for (const priceData of initialPrices) {
        await prisma.priceFeed.create({
            data: {
                ...priceData,
                timestamp: new Date(),
            },
        });
    }
    console.log('Created initial price feeds');

    console.log('Seeding completed!');
}

main()
    .catch((e) => {
        console.error(e);
        process.exit(1);
    })
    .finally(async () => {
        await prisma.$disconnect();
    });

