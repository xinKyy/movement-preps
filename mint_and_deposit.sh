#!/bin/bash
run_tx() {
    echo "执行: $1"
    eval "$1"
    echo "✓ 完成"
    echo ""
}


MODULE_ADDRESS="0x34fae14ec0eb42191abe3d2cd5cbb2418c4bf88bfcb6e55dbba6df22da64da28"
LP_DEPOSIT=1000000000000000000


for market_id in 0 1 2 3 4; do
    run_tx "movement move run --function-id ${MODULE_ADDRESS}::mock_usdt::mint --args 'address:${MODULE_ADDRESS}' 'u64:${LP_DEPOSIT}' --assume-yes"

    echo "存款到市场 ${market_id}..."
    run_tx "movement move run \
        --function-id ${MODULE_ADDRESS}::perps::deposit_entry \
        --args 'u64:${market_id}' 'u64:${LP_DEPOSIT}' \
        --assume-yes"
done
