#!/bin/bash
# 启用 FA (Fungible Asset) 支持脚本
# 使用方法: USDT_METADATA_ADDR=0x... ./scripts/enable_fa.sh
#
# 此脚本用于在已部署的合约上启用真实 FA token 转账
# 运行后，所有交易将使用真实的 USDT token 而非 mock_fusd 内部记账

set -e

# ========== 配置 ==========
MODULE_ADDRESS="${MODULE_ADDRESS:-0xd4333284a4e0cd4d6d6416aacb97d9ece5412c4b9fa845e02a94f457df1b61cd}"

# USDT FA Token 的 metadata 地址 (必需)
USDT_METADATA_ADDR="${USDT_METADATA_ADDR:-}"

# USDT decimals (通常是 6 或 8)
USDT_DECIMALS="${USDT_DECIMALS:-6}"

# ========== 验证参数 ==========
if [ -z "$USDT_METADATA_ADDR" ]; then
    echo "错误: 请设置 USDT_METADATA_ADDR 环境变量"
    echo ""
    echo "使用方法:"
    echo "  USDT_METADATA_ADDR=0x... ./scripts/enable_fa.sh"
    echo ""
    echo "参数说明:"
    echo "  USDT_METADATA_ADDR - USDT FA token 的 metadata object 地址"
    echo "  MODULE_ADDRESS     - 合约地址 (可选，默认使用 Move.toml 中的地址)"
    echo "  USDT_DECIMALS      - USDT 精度 (可选，默认 6)"
    echo ""
    exit 1
fi

echo "=========================================="
echo "启用 FA (Fungible Asset) 支持"
echo "=========================================="
echo "合约地址: $MODULE_ADDRESS"
echo "USDT 地址: $USDT_METADATA_ADDR"
echo "USDT 精度: $USDT_DECIMALS"
echo "=========================================="
echo ""

# ========== Step 1: 初始化 FA Vault ==========
echo "[1/2] 初始化 FA Vault..."
echo "这将创建一个 resource account 用于持有 FA tokens"
movement move run \
    --function-id "${MODULE_ADDRESS}::perps::initialize_fa_entry" \
    --assume-yes

echo "✓ FA Vault 已初始化"
echo ""

# ========== Step 2: 注册 USDT 作为 Stablecoin ==========
echo "[2/2] 注册 USDT 作为 Stablecoin (token_id=0)..."
# symbol: USDT (hex: 55534454)
movement move run \
    --function-id "${MODULE_ADDRESS}::perps::register_stablecoin" \
    --args \
        "address:${USDT_METADATA_ADDR}" \
        "hex:55534454" \
        "u8:${USDT_DECIMALS}" \
    --assume-yes

echo "✓ USDT 已注册为 Stablecoin"
echo ""

# ========== 完成 ==========
echo "=========================================="
echo "FA 支持已成功启用!"
echo "=========================================="
echo ""
echo "变更说明:"
echo "  - 所有开仓操作将从用户钱包转出真实 USDT"
echo "  - 所有平仓操作将向用户钱包转入真实 USDT"
echo "  - 所有清算奖励将以真实 USDT 支付"
echo "  - LP 存款/提款将使用真实 USDT"
echo ""
echo "注意事项:"
echo "  - 用户需要先 approve USDT 给 vault 合约"
echo "  - Vault 地址可通过 get_vault_addr 函数查询"
echo "  - mock_fusd 内部余额将不再使用"
echo ""
echo "可选: 注册其他 Token"
echo "  # 注册 USDC (假设也是 stablecoin)"
echo "  movement move run \\"
echo "    --function-id ${MODULE_ADDRESS}::perps::register_stablecoin \\"
echo "    --args 'address:\$USDC_METADATA_ADDR' 'hex:55534443' 'u8:6' \\"
echo "    --assume-yes"
echo ""
echo "  # 注册 MOVE Token (需要 oracle 价格)"
echo "  movement move run \\"
echo "    --function-id ${MODULE_ADDRESS}::perps::register_oracle_token \\"
echo "    --args 'address:\$MOVE_METADATA_ADDR' 'hex:4d4f5645' 'u8:8' 'u64:3' \\"
echo "    --assume-yes"
echo ""

