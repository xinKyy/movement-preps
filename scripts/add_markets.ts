/**
 * 添加新市场脚本
 * 使用方法: npx tsx scripts/add_markets.ts
 */
import { Aptos, AptosConfig, Network, Account, Ed25519PrivateKey } from '@aptos-labs/ts-sdk';
import 'dotenv/config';

// ========== 配置 ==========
const MODULE_ADDRESS = process.env.MODULE_ADDRESS || '0x734efb221383e989ffe854058abcc293340c1408f81126fecb562ee7d5e6a7d0';
const ADMIN_PRIVATE_KEY = process.env.ADMIN_PRIVATE_KEY;

if (!ADMIN_PRIVATE_KEY) {
    console.error('Error: ADMIN_PRIVATE_KEY environment variable is required');
    process.exit(1);
}

// 精度常量
const PRECISION = 100_000_000n;

// 市场配置
const MARKET_CONFIG = {
    maxLeverage: 100n * PRECISION,      // 100x
    initMr: PRECISION / 10n,            // 10%
    maintMr: PRECISION / 16n,           // 6.25%
    feeRate: PRECISION / 1000n,         // 0.1%
    liqRewardRate: PRECISION / 20n,     // 5%
    settlementTokenId: 0n,
};

// 要添加的市场
const NEW_MARKETS = [
    {
        symbol: 'SOL/USDT',
        baseAsset: 'SOL',
        quoteAsset: 'USDT',
        initialPrice: 200n * PRECISION,  // $200
    },
    {
        symbol: 'MOVE/USDT',
        baseAsset: 'MOVE',
        quoteAsset: 'USDT',
        initialPrice: 1n * PRECISION,    // $1
    },
    {
        symbol: 'ARB/USDT',
        baseAsset: 'ARB',
        quoteAsset: 'USDT',
        initialPrice: 1n * PRECISION,    // $1
    },
];

// 字符串转 hex bytes
function stringToBytes(str: string): Uint8Array {
    return new TextEncoder().encode(str);
}

async function main() {
    console.log('==========================================');
    console.log('添加新市场到永续合约');
    console.log('==========================================');
    console.log(`合约地址: ${MODULE_ADDRESS}`);
    console.log(`最大杠杆: 100x`);
    console.log('==========================================\n');

    // 初始化 Aptos 客户端
    const config = new AptosConfig({
        network: Network.CUSTOM,
        fullnode: process.env.CHAIN_RPC_URL || 'https://testnet.movementnetwork.xyz/v1',
    });
    const aptos = new Aptos(config);

    // 创建 admin 账户
    const privateKey = new Ed25519PrivateKey(ADMIN_PRIVATE_KEY);
    const admin = Account.fromPrivateKey({ privateKey });
    console.log(`Admin 地址: ${admin.accountAddress.toString()}\n`);

    // 添加每个市场
    for (let i = 0; i < NEW_MARKETS.length; i++) {
        const market = NEW_MARKETS[i];
        console.log(`[${i + 1}/${NEW_MARKETS.length}] 添加 ${market.symbol} 市场...`);

        try {
            const transaction = await aptos.transaction.build.simple({
                sender: admin.accountAddress,
                data: {
                    function: `${MODULE_ADDRESS}::perps::register_market_entry`,
                    functionArguments: [
                        stringToBytes(market.symbol),
                        stringToBytes(market.baseAsset),
                        stringToBytes(market.quoteAsset),
                        MARKET_CONFIG.maxLeverage,
                        MARKET_CONFIG.initMr,
                        MARKET_CONFIG.maintMr,
                        MARKET_CONFIG.feeRate,
                        MARKET_CONFIG.liqRewardRate,
                        market.initialPrice,
                        MARKET_CONFIG.settlementTokenId,
                    ],
                },
            });

            const pendingTx = await aptos.signAndSubmitTransaction({
                signer: admin,
                transaction,
            });

            const result = await aptos.waitForTransaction({
                transactionHash: pendingTx.hash,
            });

            if (result.success) {
                console.log(`  ✓ ${market.symbol} 市场已添加`);
                console.log(`    交易哈希: ${pendingTx.hash}`);
            } else {
                console.error(`  ✗ ${market.symbol} 添加失败`);
                console.error(`    错误: ${result.vm_status}`);
            }
        } catch (error) {
            console.error(`  ✗ ${market.symbol} 添加失败`);
            console.error(`    错误: ${error}`);
        }

        console.log('');
    }

    console.log('==========================================');
    console.log('市场添加完成!');
    console.log('==========================================');
    console.log('市场列表:');
    console.log('  ID 0: BTC/USDT');
    console.log('  ID 1: ETH/USDT');
    console.log('  ID 2: SOL/USDT (新)');
    console.log('  ID 3: MOVE/USDT (新)');
    console.log('  ID 4: ARB/USDT (新)');
    console.log('==========================================');
    console.log('\n下一步: 运行数据库种子更新后端数据');
    console.log('  cd backend && bun run db:seed');
}

main().catch(console.error);
