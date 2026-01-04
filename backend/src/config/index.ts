/**
 * 配置读取层
 * 从环境变量读取配置，提供类型安全的访问
 */

function env(key: string, defaultValue?: string): string {
    const value = process.env[key] ?? defaultValue;
    if (value === undefined) {
        throw new Error(`Missing required environment variable: ${key}`);
    }
    return value;
}

function envInt(key: string, defaultValue: number): number {
    const value = process.env[key];
    if (value === undefined) return defaultValue;
    const parsed = parseInt(value, 10);
    if (isNaN(parsed)) {
        throw new Error(`Environment variable ${key} must be a valid integer`);
    }
    return parsed;
}

function envFloat(key: string, defaultValue: number): number {
    const value = process.env[key];
    if (value === undefined) return defaultValue;
    const parsed = parseFloat(value);
    if (isNaN(parsed)) {
        throw new Error(`Environment variable ${key} must be a valid number`);
    }
    return parsed;
}

function envBool(key: string, defaultValue: boolean): boolean {
    const value = process.env[key];
    if (value === undefined) return defaultValue;
    return value.toLowerCase() === 'true' || value === '1';
}

export const config = {
    // ========== 数据库 ==========
    DATABASE_URL: env('DATABASE_URL', 'postgresql://postgres:postgres@localhost:5432/movement_perps?schema=public'),

    // ========== 链配置 ==========
    CHAIN_RPC_URL: env('CHAIN_RPC_URL', 'https://testnet.movementnetwork.xyz/v1'),
    CHAIN_FAUCET_URL: env('CHAIN_FAUCET_URL', 'https://faucet.testnet.movementnetwork.xyz'),
    CHAIN_INDEXER_URL: env('CHAIN_INDEXER_URL', 'https://indexer.testnet.movementnetwork.xyz/v1/graphql'),

    // ========== 合约配置 ==========
    MODULE_ADDRESS: env('MODULE_ADDRESS', '0x734efb221383e989ffe854058abcc293340c1408f81126fecb562ee7d5e6a7d0'),
    ORACLE_ADDRESS: env('ORACLE_ADDRESS', '0x734efb221383e989ffe854058abcc293340c1408f81126fecb562ee7d5e6a7d0'),

    // ========== 私钥配置 ==========
    ADMIN_PRIVATE_KEY: env('ADMIN_PRIVATE_KEY', ''),
    LIQUIDATOR_PRIVATE_KEY: env('LIQUIDATOR_PRIVATE_KEY', ''),

    // ========== 价格源配置 ==========
    BINANCE_API_URL: env('BINANCE_API_URL', 'https://api.binance.com'),
    PRICE_UPDATE_INTERVAL: envInt('PRICE_UPDATE_INTERVAL', 30000),
    PRICE_DEVIATION_THRESHOLD: envFloat('PRICE_DEVIATION_THRESHOLD', 0.005),

    // ========== 清算器配置 ==========
    LIQUIDATOR_POLL_INTERVAL: envInt('LIQUIDATOR_POLL_INTERVAL', 5000),

    // ========== API配置 ==========
    API_PORT: envInt('PORT', 0) || envInt('API_PORT', 3000), // Railway uses PORT
    API_KEY_SECRET: env('API_KEY_SECRET', ''),

    // ========== 日志配置 ==========
    LOG_LEVEL: env('LOG_LEVEL', 'info'),

    // ========== 常量 ==========
    /** 固定点数精度 (1e8) */
    PRECISION: 100_000_000n,
} as const;

export type Config = typeof config;

