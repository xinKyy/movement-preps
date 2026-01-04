/**
 * Movement 测试网集成测试
 * 测试 Perps 合约的完整业务流程
 */

const {
    Aptos,
    AptosConfig,
    Network,
    Account,
    Ed25519PrivateKey,
} = require("@aptos-labs/ts-sdk");
require("dotenv").config();

// Movement 测试网配置
const MOVEMENT_TESTNET_CONFIG = {
    fullnode: process.env.APTOS_NODE_URL,
    faucet: process.env.APTOS_FAUCET_URL,
    indexer: process.env.APTOS_INDEXER_URL
};

// 从环境变量获取配置
const MODULE_ADDRESS = process.env.MODULE_ADDRESS;
const ADMIN_PRIVATE_KEY = process.env.ADMIN_PRIVATE_KEY;

// 精度常量 (10^8)
const PRECISION = 100000000n;

// 辅助函数：将数字转换为 fixed point
function toFixed(value) {
    return BigInt(Math.floor(value * Number(PRECISION)));
}

// 辅助函数：将 fixed point 转换为数字
function fromFixed(value) {
    return Number(BigInt(value)) / Number(PRECISION);
}

class PerpsTestClient {
    constructor() {
        const config = new AptosConfig({
            fullnode: MOVEMENT_TESTNET_CONFIG.fullnode,
            indexer: MOVEMENT_TESTNET_CONFIG.indexer,
        });
        this.aptos = new Aptos(config);
        this.moduleAddress = MODULE_ADDRESS;
    }

    /**
     * 从私钥创建账户
     */
    createAccountFromPrivateKey(privateKeyHex) {
        const privateKey = new Ed25519PrivateKey(privateKeyHex);
        return Account.fromPrivateKey({ privateKey });
    }

    /**
     * 创建随机账户
     */
    createRandomAccount() {
        return Account.generate();
    }

    /**
     * 获取账户余额
     */
    async getBalance(address) {
        try {
            const resources = await this.aptos.getAccountResources({
                accountAddress: address,
            });
            const coinResource = resources.find(
                (r) => r.type === "0x1::coin::CoinStore<0x1::aptos_coin::AptosCoin>"
            );
            return coinResource ? BigInt(coinResource.data.coin.value) : 0n;
        } catch (error) {
            return 0n;
        }
    }

    /**
     * 从水龙头获取测试代币
     */
    async fundAccount(address, amount = 100000000) {
        try {
            const response = await fetch(
                `${MOVEMENT_TESTNET_CONFIG.faucet}?address=${address}&amount=${amount}`,
                { method: "POST" }
            );
            if (!response.ok) {
                throw new Error(`Faucet error: ${response.statusText}`);
            }
            // 等待交易确认
            await new Promise((resolve) => setTimeout(resolve, 2000));
            return true;
        } catch (error) {
            console.warn("水龙头资金获取失败:", error.message);
            return false;
        }
    }

    /**
     * 调用 entry 函数
     */
    async submitTransaction(account, functionId, args = [], typeArgs = []) {
        try {
            const transaction = await this.aptos.transaction.build.simple({
                sender: account.accountAddress,
                data: {
                    function: functionId,
                    typeArguments: typeArgs,
                    functionArguments: args,
                },
            });

            const signedTxn = await this.aptos.transaction.sign({
                signer: account,
                transaction,
            });

            const pendingTxn = await this.aptos.transaction.submit.simple({
                transaction,
                senderAuthenticator: signedTxn,
            });

            const result = await this.aptos.waitForTransaction({
                transactionHash: pendingTxn.hash,
            });

            return { success: result.success, hash: pendingTxn.hash, result };
        } catch (error) {
            return { success: false, error: error.message };
        }
    }

    /**
     * 调用 view 函数
     */
    async viewFunction(functionId, args = [], typeArgs = []) {
        try {
            const result = await this.aptos.view({
                payload: {
                    function: functionId,
                    typeArguments: typeArgs,
                    functionArguments: args,
                },
            });
            return { success: true, result };
        } catch (error) {
            return { success: false, error: error.message };
        }
    }

    /**
     * 检查资源是否存在
     */
    async checkResourceExists(address, resourceType) {
        try {
            const resources = await this.aptos.getAccountResources({
                accountAddress: address,
            });
            return resources.some((r) => r.type === resourceType);
        } catch (error) {
            return false;
        }
    }

    /**
     * 获取资源数据
     */
    async getResource(address, resourceType) {
        try {
            const resource = await this.aptos.getAccountResource({
                accountAddress: address,
                resourceType,
            });
            return { success: true, data: resource };
        } catch (error) {
            return { success: false, error: error.message };
        }
    }

    // ========== Perps 合约特定方法 ==========

    /**
     * 初始化系统
     */
    async initialize(account, initialPrice) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::initialize`,
            [initialPrice.toString()]
        );
    }

    /**
     * 注册市场
     */
    async registerMarket(account, symbol, baseAsset, quoteAsset, config) {
        // 将字符串转换为 hex bytes
        const symbolHex = Buffer.from(symbol).toString("hex");
        const baseHex = Buffer.from(baseAsset).toString("hex");
        const quoteHex = Buffer.from(quoteAsset).toString("hex");

        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::register_market`,
            [
                Array.from(Buffer.from(symbol)),
                Array.from(Buffer.from(baseAsset)),
                Array.from(Buffer.from(quoteAsset)),
                config,
            ]
        );
    }

    /**
     * 存款
     */
    async deposit(account, marketId, amount) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::deposit`,
            [marketId.toString(), amount.toString()]
        );
    }

    /**
     * 取款
     */
    async withdraw(account, marketId, shares) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::withdraw`,
            [marketId.toString(), shares.toString()]
        );
    }

    /**
     * 开仓
     */
    async openPosition(account, marketId, isLong, margin, leverage, oracleAddr) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::open_position`,
            [
                marketId.toString(),
                isLong,
                margin.toString(),
                leverage.toString(),
                oracleAddr,
            ]
        );
    }

    /**
     * 平仓
     */
    async closePosition(account, marketId, positionId, oracleAddr) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::close_position`,
            [marketId.toString(), positionId.toString(), oracleAddr]
        );
    }

    /**
     * 更新价格
     */
    async updatePrice(account, oracleAddr, price) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::update_price`,
            [oracleAddr, price.toString()]
        );
    }

    /**
     * 获取当前价格
     */
    async getCurrentPrice(oracleAddr) {
        return this.viewFunction(
            `${this.moduleAddress}::perps::get_current_price`,
            [oracleAddr]
        );
    }

    /**
     * 获取金库价值
     */
    async getVaultValue(accountAddr, marketId) {
        return this.viewFunction(
            `${this.moduleAddress}::perps::get_vault_value`,
            [accountAddr, marketId.toString()]
        );
    }

    /**
     * 获取金库总份额
     */
    async getVaultTotalShares(accountAddr, marketId) {
        return this.viewFunction(
            `${this.moduleAddress}::perps::get_vault_total_shares`,
            [accountAddr, marketId.toString()]
        );
    }

    /**
     * 获取仓位权益
     */
    async getPositionEquity(accountAddr, marketId, positionId, currentPrice) {
        return this.viewFunction(
            `${this.moduleAddress}::perps::get_position_equity`,
            [
                accountAddr,
                marketId.toString(),
                positionId.toString(),
                currentPrice.toString(),
            ]
        );
    }

    /**
     * 获取保证金率
     */
    async getMarginRatio(accountAddr, marketId, positionId, currentPrice) {
        return this.viewFunction(
            `${this.moduleAddress}::perps::get_margin_ratio`,
            [
                accountAddr,
                marketId.toString(),
                positionId.toString(),
                currentPrice.toString(),
            ]
        );
    }

    /**
     * 暂停系统
     */
    async pauseSystem(account) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::pause_system`,
            []
        );
    }

    /**
     * 恢复系统
     */
    async unpauseSystem(account) {
        return this.submitTransaction(
            account,
            `${this.moduleAddress}::perps::unpause_system`,
            []
        );
    }
}

/**
 * 运行集成测试
 */
async function runIntegrationTests(logTest) {
    // 验证必需的环境变量
    if (!MODULE_ADDRESS) {
        console.error("错误: 请在 .env 文件中设置 MODULE_ADDRESS");
        console.log("示例: MODULE_ADDRESS=0x123abc...");
        process.exit(1);
    }

    const client = new PerpsTestClient();
    let adminAccount;

    // 初始化管理员账户
    if (ADMIN_PRIVATE_KEY) {
        try {
            adminAccount = client.createAccountFromPrivateKey(ADMIN_PRIVATE_KEY);
            console.log(`管理员地址: ${adminAccount.accountAddress.toString()}`);
        } catch (error) {
            console.error("私钥格式错误:", error.message);
            process.exit(1);
        }
    } else {
        console.log("未提供 ADMIN_PRIVATE_KEY，将使用只读测试模式");
    }

    console.log(`\n合约地址: ${MODULE_ADDRESS}`);
    console.log(`网络: Movement Testnet`);
    console.log(`RPC: ${MOVEMENT_TESTNET_CONFIG.fullnode}\n`);

    // 测试 1: 检查网络连接
    try {
        const ledgerInfo = await client.aptos.getLedgerInfo();
        logTest("网络连接", true, null);
        console.log(`  区块高度: ${ledgerInfo.block_height}`);
    } catch (error) {
        logTest("网络连接", false, error);
        return; // 网络不可用，停止测试
    }

    // 测试 2: 检查管理员账户余额
    if (adminAccount) {
        try {
            const balance = await client.getBalance(
                adminAccount.accountAddress.toString()
            );
            const hasBalance = balance > 0n;
            logTest("管理员账户余额", hasBalance, null);
            console.log(`  余额: ${fromFixed(balance)} APT`);

            if (!hasBalance) {
                console.log("  尝试从水龙头获取代币...");
                await client.fundAccount(adminAccount.accountAddress.toString());
            }
        } catch (error) {
            logTest("管理员账户余额", false, error);
        }
    }

    // 测试 3: 检查合约模块是否已部署
    try {
        const modules = await client.aptos.getAccountModules({
            accountAddress: MODULE_ADDRESS,
        });
        const hasPerpsModule = modules.some(
            (m) => m.abi?.name === "perps"
        );
        logTest("合约模块部署", hasPerpsModule, null);
        if (hasPerpsModule) {
            console.log(`  已部署模块: ${modules.map((m) => m.abi?.name).join(", ")}`);
        }
    } catch (error) {
        logTest("合约模块部署", false, error);
        return; // 合约未部署，停止后续测试
    }

    // 测试 4: 检查 AdminConfig 资源
    try {
        const resourceExists = await client.checkResourceExists(
            MODULE_ADDRESS,
            `${MODULE_ADDRESS}::admin::AdminConfig`
        );
        logTest("AdminConfig 资源", resourceExists, null);
    } catch (error) {
        logTest("AdminConfig 资源", false, error);
    }

    // 测试 5: 检查 Oracle 资源
    try {
        const resourceExists = await client.checkResourceExists(
            MODULE_ADDRESS,
            `${MODULE_ADDRESS}::oracle::Oracle`
        );
        logTest("Oracle 资源", resourceExists, null);
    } catch (error) {
        logTest("Oracle 资源", false, error);
    }

    // 测试 6: 检查 MarketRegistry 资源
    try {
        const resourceExists = await client.checkResourceExists(
            MODULE_ADDRESS,
            `${MODULE_ADDRESS}::markets::MarketRegistry`
        );
        logTest("MarketRegistry 资源", resourceExists, null);
    } catch (error) {
        logTest("MarketRegistry 资源", false, error);
    }

    // 测试 7: 检查 MarketVaults 资源
    try {
        const resourceExists = await client.checkResourceExists(
            MODULE_ADDRESS,
            `${MODULE_ADDRESS}::perps::MarketVaults`
        );
        logTest("MarketVaults 资源", resourceExists, null);
    } catch (error) {
        logTest("MarketVaults 资源", false, error);
    }

    // 测试 8: 获取当前价格 (view 函数测试)
    try {
        const priceResult = await client.getCurrentPrice(MODULE_ADDRESS);
        if (priceResult.success) {
            const [price, timestamp] = priceResult.result;
            logTest("获取当前价格", true, null);
            console.log(`  价格: $${fromFixed(price)}`);
            console.log(`  时间戳: ${timestamp}`);
        } else {
            logTest("获取当前价格", false, new Error(priceResult.error));
        }
    } catch (error) {
        logTest("获取当前价格", false, error);
    }

    // 测试 9: 获取金库数据 (如果已初始化)
    try {
        const vaultResult = await client.getVaultValue(MODULE_ADDRESS, 0);
        if (vaultResult.success) {
            logTest("获取金库价值", true, null);
            console.log(`  金库价值: ${fromFixed(vaultResult.result[0])}`);
        } else {
            // 可能金库未初始化
            logTest("获取金库价值", false, new Error(vaultResult.error));
        }
    } catch (error) {
        logTest("获取金库价值", false, error);
    }

    // ===== 写操作测试 (需要管理员账户) =====
    if (adminAccount) {
        console.log("\n--- 写操作测试 ---\n");

        // 测试 10: 更新价格
        try {
            const newPrice = toFixed(51000); // $51,000
            const updateResult = await client.updatePrice(
                adminAccount,
                MODULE_ADDRESS,
                newPrice
            );
            logTest("更新价格", updateResult.success,
                updateResult.success ? null : new Error(updateResult.error));
            if (updateResult.success) {
                console.log(`  交易哈希: ${updateResult.hash}`);
            }
        } catch (error) {
            logTest("更新价格", false, error);
        }

        // 测试 11: 暂停/恢复系统
        try {
            const pauseResult = await client.pauseSystem(adminAccount);
            if (pauseResult.success) {
                logTest("暂停系统", true, null);

                // 立即恢复
                const unpauseResult = await client.unpauseSystem(adminAccount);
                logTest("恢复系统", unpauseResult.success,
                    unpauseResult.success ? null : new Error(unpauseResult.error));
            } else {
                logTest("暂停系统", false, new Error(pauseResult.error));
            }
        } catch (error) {
            logTest("暂停/恢复系统", false, error);
        }
    }
}

module.exports = { runIntegrationTests, PerpsTestClient, toFixed, fromFixed };
