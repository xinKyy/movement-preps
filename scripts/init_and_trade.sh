#!/bin/bash

# Perps 合约初始化和交易脚本
# 从部署到下单的完整流程
# 支持 FA (Fungible Asset) 和 mock_fusd 双模式

set -e

# ========== 配置 ==========
# 从环境变量读取，或使用默认值
MODULE_ADDRESS="${MODULE_ADDRESS:-0x34fae14ec0eb42191abe3d2cd5cbb2418c4bf88bfcb6e55dbba6df22da64da28}"
USER_ADDRESS="${USER_ADDRESS:-$MODULE_ADDRESS}"

# FA Token 地址 (初始化时自动获取)
USDT_METADATA_ADDR=""

# 精度常量
PRECISION=100000000

# 价格配置 (固定点数)
BTC_PRICE=$((100000 * PRECISION))      # BTC = 100,000 USD
ETH_PRICE=$((3500 * PRECISION))        # ETH = 3,500 USD
SOL_PRICE=$((200 * PRECISION))         # SOL = 200 USD
MOVE_PRICE=$((1 * PRECISION))          # MOVE = 1 USD
ARB_PRICE=$((1 * PRECISION))           # ARB = 1 USD

BTC_LIQUIDATION_PRICE=$((80000 * PRECISION))   # BTC 清算价格 (下跌 20%)
ETH_LIQUIDATION_PRICE=$((4200 * PRECISION))    # ETH 清算价格 (上涨 20%)

# 金额配置
LP_DEPOSIT=$((10000 * PRECISION))      # LP 存入 10,000 USDT
USER_MINT=$((100000 * PRECISION))      # 给用户 mint 100,000 USDT
TRADE_MARGIN=$((100 * PRECISION))      # 交易保证金 100 USDT
TRADE_LEVERAGE=$((10 * PRECISION))     # 10x 杠杆 (in fixed point)

# 清算者地址
LIQUIDATOR_ADDRESS="${LIQUIDATOR_ADDRESS:-$MODULE_ADDRESS}"

# 市场配置 (与 seed.ts 保持一致)
MAX_LEVERAGE=$((100 * PRECISION))                   # 100x 杠杆
INIT_MR=$((PRECISION / 10))                         # 10% 初始保证金率
MAINT_MR=$((PRECISION / 16))                        # 6.25% 维持保证金率
FEE_RATE=$((PRECISION / 1000))                      # 0.1% 手续费
LIQ_REWARD_RATE=$((PRECISION / 20))                 # 5% 清算奖励
SETTLEMENT_TOKEN_ID=0                                # 结算代币 ID

# ========== 辅助函数 ==========
log() {
    echo ""
    echo "=========================================="
    echo "$1"
    echo "=========================================="
}

run_tx() {
    echo "执行: $1"
    eval "$1"
    echo "✓ 完成"
    echo ""
    sleep 2
}

# 将字符串转换为 hex
to_hex() {
    echo -n "$1" | xxd -p | tr -d '\n'
}

# ========== 主流程 ==========

log "1. 部署合约"
run_tx "movement move publish --named-addresses perps=${MODULE_ADDRESS} --assume-yes"

log "2. 初始化 Perps 系统"
run_tx "movement move run --function-id ${MODULE_ADDRESS}::perps::initialize_entry --assume-yes"

log "3. 初始化 Mock USDT (真实 FA Token)"
run_tx "movement move run --function-id ${MODULE_ADDRESS}::mock_usdt::initialize --assume-yes"

# 获取 Mock USDT metadata 地址
echo "获取 Mock USDT metadata 地址..."
USDT_METADATA_ADDR=$(movement move view \
    --function-id ${MODULE_ADDRESS}::mock_usdt::view_metadata_address \
    --args "address:${MODULE_ADDRESS}" \
    2>/dev/null | grep -oP '0x[a-fA-F0-9]+' | head -1)

if [ -z "$USDT_METADATA_ADDR" ]; then
    echo "⚠️  无法获取 metadata 地址，尝试计算..."
    # 如果 view 失败，用 object::create_named_object 的确定性地址计算
    # 但一般情况下 view 应该能工作
    USDT_METADATA_ADDR="0x0"
fi
echo "Mock USDT Metadata: ${USDT_METADATA_ADDR}"

log "4. 初始化 FA Vault (真实 Token 转账)"
run_tx "movement move run --function-id ${MODULE_ADDRESS}::perps::initialize_fa_entry --assume-yes"

log "5. 注册 USDT 作为 Stablecoin (token_id=0)"
# symbol: USDT (hex: 55534454)
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::register_stablecoin \
    --args 'address:${USDT_METADATA_ADDR}' 'hex:55534454' 'u8:6' \
    --assume-yes"

echo "✓ FA Vault 已启用，Mock USDT 真实转账已开启"

# ========== 注册市场 (5个市场，与 seed.ts 一致) ==========

log "6. 注册 BTC/USDT 市场 (market_id=0)"
# symbol: BTC/USDT (hex: 4254432f55534454)
# base_asset: BTC (hex: 425443)
# quote_asset: USDT (hex: 55534454)
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::register_market_entry \
    --args 'hex:4254432f55534454' 'hex:425443' 'hex:55534454' \
           'u64:${MAX_LEVERAGE}' 'u64:${INIT_MR}' 'u64:${MAINT_MR}' \
           'u64:${FEE_RATE}' 'u64:${LIQ_REWARD_RATE}' 'u64:${BTC_PRICE}' 'u64:${SETTLEMENT_TOKEN_ID}' \
    --assume-yes"

log "7. 注册 ETH/USDT 市场 (market_id=1)"
# symbol: ETH/USDT (hex: 4554482f55534454)
# base_asset: ETH (hex: 455448)
# quote_asset: USDT (hex: 55534454)
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::register_market_entry \
    --args 'hex:4554482f55534454' 'hex:455448' 'hex:55534454' \
           'u64:${MAX_LEVERAGE}' 'u64:${INIT_MR}' 'u64:${MAINT_MR}' \
           'u64:${FEE_RATE}' 'u64:${LIQ_REWARD_RATE}' 'u64:${ETH_PRICE}' 'u64:${SETTLEMENT_TOKEN_ID}' \
    --assume-yes"

log "8. 注册 SOL/USDT 市场 (market_id=2)"
# symbol: SOL/USDT (hex: 534f4c2f55534454)
# base_asset: SOL (hex: 534f4c)
# quote_asset: USDT (hex: 55534454)
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::register_market_entry \
    --args 'hex:534f4c2f55534454' 'hex:534f4c' 'hex:55534454' \
           'u64:${MAX_LEVERAGE}' 'u64:${INIT_MR}' 'u64:${MAINT_MR}' \
           'u64:${FEE_RATE}' 'u64:${LIQ_REWARD_RATE}' 'u64:${SOL_PRICE}' 'u64:${SETTLEMENT_TOKEN_ID}' \
    --assume-yes"

log "9. 注册 MOVE/USDT 市场 (market_id=3)"
# symbol: MOVE/USDT (hex: 4d4f56452f55534454)
# base_asset: MOVE (hex: 4d4f5645)
# quote_asset: USDT (hex: 55534454)
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::register_market_entry \
    --args 'hex:4d4f56452f55534454' 'hex:4d4f5645' 'hex:55534454' \
           'u64:${MAX_LEVERAGE}' 'u64:${INIT_MR}' 'u64:${MAINT_MR}' \
           'u64:${FEE_RATE}' 'u64:${LIQ_REWARD_RATE}' 'u64:${MOVE_PRICE}' 'u64:${SETTLEMENT_TOKEN_ID}' \
    --assume-yes"

log "10. 注册 ARB/USDT 市场 (market_id=4)"
# symbol: ARB/USDT (hex: 4152422f55534454)
# base_asset: ARB (hex: 415242)
# quote_asset: USDT (hex: 55534454)
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::register_market_entry \
    --args 'hex:4152422f55534454' 'hex:415242' 'hex:55534454' \
           'u64:${MAX_LEVERAGE}' 'u64:${INIT_MR}' 'u64:${MAINT_MR}' \
           'u64:${FEE_RATE}' 'u64:${LIQ_REWARD_RATE}' 'u64:${ARB_PRICE}' 'u64:${SETTLEMENT_TOKEN_ID}' \
    --assume-yes"

# ========== 用户和流动性设置 ==========

log "11. 给用户 Mint Mock USDT (真实 FA Token)"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::mock_usdt::mint \
    --args 'address:${USER_ADDRESS}' 'u64:${USER_MINT}' \
    --assume-yes"

log "12. LP 存款到所有市场 Vault"
for market_id in 0 1 2 3 4; do
    echo "存款到市场 ${market_id}..."
    run_tx "movement move run \
        --function-id ${MODULE_ADDRESS}::perps::deposit_entry \
        --args 'u64:${market_id}' 'u64:${LP_DEPOSIT}' \
        --assume-yes"
done

# ========== 更新价格 ==========

log "13. 更新所有市场价格"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::update_price_entry \
    --args 'address:${MODULE_ADDRESS}' 'u64:0' 'u64:${BTC_PRICE}' \
    --assume-yes"

run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::update_price_entry \
    --args 'address:${MODULE_ADDRESS}' 'u64:1' 'u64:${ETH_PRICE}' \
    --assume-yes"

run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::update_price_entry \
    --args 'address:${MODULE_ADDRESS}' 'u64:2' 'u64:${SOL_PRICE}' \
    --assume-yes"

run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::update_price_entry \
    --args 'address:${MODULE_ADDRESS}' 'u64:3' 'u64:${MOVE_PRICE}' \
    --assume-yes"

run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::update_price_entry \
    --args 'address:${MODULE_ADDRESS}' 'u64:4' 'u64:${ARB_PRICE}' \
    --assume-yes"

# ========== 交易演示 ==========

log "14. 开仓 - 做多 BTC (market_id=0)"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::open_position_entry \
    --args 'u64:0' 'bool:true' 'u64:${TRADE_MARGIN}' 'u64:${TRADE_LEVERAGE}' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

log "15. 开仓 - 做空 ETH (market_id=1)"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::open_position_entry \
    --args 'u64:1' 'bool:false' 'u64:${TRADE_MARGIN}' 'u64:${TRADE_LEVERAGE}' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

log "16. 平仓 - BTC 仓位"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::close_position_by_trader_entry \
    --args 'u64:0' 'u64:0' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

log "17. 平仓 - ETH 仓位"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::close_position_by_trader_entry \
    --args 'u64:1' 'u64:0' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

# ========== 清算演示 ==========

log "18. 开仓用于清算测试"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::open_position_entry \
    --args 'u64:0' 'bool:true' 'u64:${TRADE_MARGIN}' 'u64:${TRADE_LEVERAGE}' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::open_position_entry \
    --args 'u64:1' 'bool:false' 'u64:${TRADE_MARGIN}' 'u64:${TRADE_LEVERAGE}' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

log "19. 更新价格触发清算"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::update_price_entry \
    --args 'address:${MODULE_ADDRESS}' 'u64:0' 'u64:${BTC_LIQUIDATION_PRICE}' \
    --assume-yes"

run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::update_price_entry \
    --args 'address:${MODULE_ADDRESS}' 'u64:1' 'u64:${ETH_LIQUIDATION_PRICE}' \
    --assume-yes"

log "20. 执行清算"
run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::liquidate_entry \
    --args 'address:${LIQUIDATOR_ADDRESS}' 'address:${USER_ADDRESS}' 'u64:0' 'u64:1' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

run_tx "movement move run \
    --function-id ${MODULE_ADDRESS}::perps::liquidate_entry \
    --args 'address:${LIQUIDATOR_ADDRESS}' 'address:${USER_ADDRESS}' 'u64:1' 'u64:1' 'address:${MODULE_ADDRESS}' \
    --assume-yes"

# ========== 完成 ==========

log "全部完成!"
echo ""
echo "摘要:"
echo "  - 合约地址: ${MODULE_ADDRESS}"
echo "  - 用户地址: ${USER_ADDRESS}"
echo "  - 清算者地址: ${LIQUIDATOR_ADDRESS}"
echo "  - Mock USDT: ${USDT_METADATA_ADDR}"
echo "  - FA 模式: 已启用 (真实 FA Token 转账)"
echo ""
echo "市场列表:"
echo "  ID 0: BTC/USDT @ \$$(echo "scale=0; ${BTC_PRICE} / ${PRECISION}" | bc)"
echo "  ID 1: ETH/USDT @ \$$(echo "scale=0; ${ETH_PRICE} / ${PRECISION}" | bc)"
echo "  ID 2: SOL/USDT @ \$$(echo "scale=0; ${SOL_PRICE} / ${PRECISION}" | bc)"
echo "  ID 3: MOVE/USDT @ \$$(echo "scale=0; ${MOVE_PRICE} / ${PRECISION}" | bc)"
echo "  ID 4: ARB/USDT @ \$$(echo "scale=0; ${ARB_PRICE} / ${PRECISION}" | bc)"
echo ""
echo "市场配置:"
echo "  - 最大杠杆: 100x"
echo "  - 初始保证金率: 10%"
echo "  - 维持保证金率: 6.25%"
echo "  - 手续费率: 0.1%"
echo "  - 清算奖励率: 5%"
echo ""
echo "下一步: 运行后端数据库种子"
echo "  cd backend && bun run db:seed"
echo ""
