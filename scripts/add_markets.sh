#!/bin/bash
# 添加新市场脚本
# 使用方法: ./scripts/add_markets.sh
#
# 此脚本用于向已部署的合约添加额外市场
# 假设合约已初始化，BTC/USDT 和 ETH/USDT 市场已存在

set -e

# ========== 配置 ==========
# 修改为你的合约地址
MODULE_ADDRESS="${MODULE_ADDRESS:-0xd4333284a4e0cd4d6d6416aacb97d9ece5412c4b9fa845e02a94f457df1b61cd}"

# 精度常量 (1e8)
PRECISION=100000000

# ========== 市场参数 (与 seed.ts 保持一致) ==========
MAX_LEVERAGE=$((100 * PRECISION))      # 100x
INIT_MR=$((PRECISION / 10))            # 10%
MAINT_MR=$((PRECISION / 16))           # 6.25%
FEE_RATE=$((PRECISION / 1000))         # 0.1%
LIQ_REWARD_RATE=$((PRECISION / 20))    # 5%
SETTLEMENT_TOKEN_ID=0                   # 结算代币ID

# ========== 价格 (固定点数，与 seed.ts 保持一致) ==========
SOL_PRICE=$((200 * PRECISION))         # $200
MOVE_PRICE=$((1 * PRECISION))          # $1
ARB_PRICE=$((1 * PRECISION))           # $1

echo "=========================================="
echo "添加新市场到永续合约"
echo "=========================================="
echo "合约地址: $MODULE_ADDRESS"
echo "最大杠杆: 100x"
echo "初始保证金率: 10%"
echo "维护保证金率: 6.25%"
echo "手续费率: 0.1%"
echo "清算奖励率: 5%"
echo "=========================================="

# ========== 添加 SOL/USDT 市场 (market_id = 2) ==========
echo ""
echo "[1/3] 添加 SOL/USDT 市场 (market_id=2)..."
# symbol: SOL/USDT (hex: 534f4c2f55534454)
# base_asset: SOL (hex: 534f4c)
# quote_asset: USDT (hex: 55534454)
movement move run \
    --function-id "${MODULE_ADDRESS}::perps::register_market_entry" \
    --args \
        "hex:534f4c2f55534454" \
        "hex:534f4c" \
        "hex:55534454" \
        "u64:${MAX_LEVERAGE}" \
        "u64:${INIT_MR}" \
        "u64:${MAINT_MR}" \
        "u64:${FEE_RATE}" \
        "u64:${LIQ_REWARD_RATE}" \
        "u64:${SOL_PRICE}" \
        "u64:${SETTLEMENT_TOKEN_ID}" \
    --assume-yes

echo "✓ SOL/USDT 市场已添加 (price: \$200)"

# ========== 添加 MOVE/USDT 市场 (market_id = 3) ==========
echo ""
echo "[2/3] 添加 MOVE/USDT 市场 (market_id=3)..."
# symbol: MOVE/USDT (hex: 4d4f56452f55534454)
# base_asset: MOVE (hex: 4d4f5645)
# quote_asset: USDT (hex: 55534454)
movement move run \
    --function-id "${MODULE_ADDRESS}::perps::register_market_entry" \
    --args \
        "hex:4d4f56452f55534454" \
        "hex:4d4f5645" \
        "hex:55534454" \
        "u64:${MAX_LEVERAGE}" \
        "u64:${INIT_MR}" \
        "u64:${MAINT_MR}" \
        "u64:${FEE_RATE}" \
        "u64:${LIQ_REWARD_RATE}" \
        "u64:${MOVE_PRICE}" \
        "u64:${SETTLEMENT_TOKEN_ID}" \
    --assume-yes

echo "✓ MOVE/USDT 市场已添加 (price: \$1)"

# ========== 添加 ARB/USDT 市场 (market_id = 4) ==========
echo ""
echo "[3/3] 添加 ARB/USDT 市场 (market_id=4)..."
# symbol: ARB/USDT (hex: 4152422f55534454)
# base_asset: ARB (hex: 415242)
# quote_asset: USDT (hex: 55534454)
movement move run \
    --function-id "${MODULE_ADDRESS}::perps::register_market_entry" \
    --args \
        "hex:4152422f55534454" \
        "hex:415242" \
        "hex:55534454" \
        "u64:${MAX_LEVERAGE}" \
        "u64:${INIT_MR}" \
        "u64:${MAINT_MR}" \
        "u64:${FEE_RATE}" \
        "u64:${LIQ_REWARD_RATE}" \
        "u64:${ARB_PRICE}" \
        "u64:${SETTLEMENT_TOKEN_ID}" \
    --assume-yes

echo "✓ ARB/USDT 市场已添加 (price: \$1)"

# ========== 更新价格 ==========
echo ""
echo "更新新市场价格..."

movement move run \
    --function-id "${MODULE_ADDRESS}::perps::update_price_entry" \
    --args "address:${MODULE_ADDRESS}" "u64:2" "u64:${SOL_PRICE}" \
    --assume-yes

movement move run \
    --function-id "${MODULE_ADDRESS}::perps::update_price_entry" \
    --args "address:${MODULE_ADDRESS}" "u64:3" "u64:${MOVE_PRICE}" \
    --assume-yes

movement move run \
    --function-id "${MODULE_ADDRESS}::perps::update_price_entry" \
    --args "address:${MODULE_ADDRESS}" "u64:4" "u64:${ARB_PRICE}" \
    --assume-yes

echo "✓ 所有价格已更新"

echo ""
echo "=========================================="
echo "所有市场添加完成!"
echo "=========================================="
echo ""
echo "市场列表:"
echo "  ID 0: BTC/USDT  @ \$100,000"
echo "  ID 1: ETH/USDT  @ \$3,500"
echo "  ID 2: SOL/USDT  @ \$200    (新)"
echo "  ID 3: MOVE/USDT @ \$1      (新)"
echo "  ID 4: ARB/USDT  @ \$1      (新)"
echo ""
echo "市场配置:"
echo "  - 最大杠杆: 100x"
echo "  - 初始保证金率: 10%"
echo "  - 维持保证金率: 6.25%"
echo "  - 手续费率: 0.1%"
echo "  - 清算奖励率: 5%"
echo "  - 结算代币: USDT (token_id=0)"
echo ""
echo "=========================================="
echo ""
echo "下一步: 运行数据库种子更新后端数据"
echo "  cd backend && bun run db:seed"
echo ""
