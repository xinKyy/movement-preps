module perps::arbitrage {
    use perps::markets::{Self, MarketId};
    use perps::oracle;
    use perps::math;

    /// Error codes
    const E_INVALID_MARKETS: u64 = 1;
    const E_INSUFFICIENT_PRICE_DIFF: u64 = 2;

    /// Minimum price difference for arbitrage (in fixed point, e.g., 0.01% = 10000)
    const MIN_ARBITRAGE_DIFF: u64 = 10000; // 0.01% * PRECISION

    /// Check if arbitrage opportunity exists between two markets
    /// Returns (price_diff, is_arbitrage_opportunity)
    /// price_diff is the absolute difference in fixed point
    public fun check_arbitrage_opportunity(
        market1_id: MarketId,
        market2_id: MarketId,
        oracle_addr: address,
        _oracle2_addr: address,  // Kept for backward compatibility, but ignored
    ): (u64, bool) {
        let market1_id_value = markets::get_market_id_value(&market1_id);
        let market2_id_value = markets::get_market_id_value(&market2_id);

        // Get prices from both markets (same oracle, different market_ids)
        let (price1, _) = oracle::get_price(oracle_addr, market1_id_value);
        let (price2, _) = oracle::get_price(oracle_addr, market2_id_value);

        // Calculate price difference
        let price_diff = if (price1 >= price2) {
            price1 - price2
        } else {
            price2 - price1
        };

        // Calculate percentage difference
        let min_price = if (price1 < price2) { price1 } else { price2 };
        if (min_price == 0) {
            return (0, false)
        };

        // price_diff_percentage = (price_diff * PRECISION) / min_price
        let price_diff_percentage = math::div_fixed(price_diff, min_price);

        // Check if difference exceeds minimum threshold
        let is_opportunity = price_diff_percentage >= MIN_ARBITRAGE_DIFF;

        (price_diff, is_opportunity)
    }

    /// Calculate arbitrage profit potential
    /// Returns potential profit in fixed point
    public fun calculate_arbitrage_profit(
        market1_id: MarketId,
        market2_id: MarketId,
        oracle_addr: address,
        _oracle2_addr: address,  // Kept for backward compatibility, but ignored
        amount: u64,
    ): u64 {
        let market1_id_value = markets::get_market_id_value(&market1_id);
        let market2_id_value = markets::get_market_id_value(&market2_id);

        let (price1, _) = oracle::get_price(oracle_addr, market1_id_value);
        let (price2, _) = oracle::get_price(oracle_addr, market2_id_value);

        if (price1 == 0 || price2 == 0) {
            return 0
        };

        // Calculate profit: buy low, sell high
        let buy_price = if (price1 < price2) { price1 } else { price2 };
        let sell_price = if (price1 > price2) { price1 } else { price2 };

        // Profit = amount * (sell_price - buy_price) / buy_price
        let price_diff = sell_price - buy_price;
        let profit_ratio = math::div_fixed(price_diff, buy_price);
        math::mul_fixed(amount, profit_ratio)
    }

    /// Detect arbitrage opportunities across multiple markets
    /// Returns list of market pairs with arbitrage opportunities
    /// Note: In Move, we'll return a simple public struct instead of a list
    public struct ArbitrageOpportunity has copy, drop, store {
        market1_id: MarketId,
        market2_id: MarketId,
        price_diff: u64,
        profit_potential: u64,
    }

    /// Check arbitrage between two specific markets
    public fun detect_arbitrage(
        market1_id: MarketId,
        market2_id: MarketId,
        oracle_addr: address,
        oracle2_addr: address,
        amount: u64,
    ): ArbitrageOpportunity {
        let (price_diff, is_opportunity) = check_arbitrage_opportunity(
            market1_id,
            market2_id,
            oracle_addr,
            oracle2_addr,
        );

        let profit = if (is_opportunity) {
            calculate_arbitrage_profit(
                market1_id,
                market2_id,
                oracle_addr,
                oracle2_addr,
                amount,
            )
        } else {
            0
        };

        ArbitrageOpportunity {
            market1_id,
            market2_id,
            price_diff,
            profit_potential: profit,
        }
    }

    /// Get minimum arbitrage difference threshold
    public fun get_min_arbitrage_diff(): u64 {
        MIN_ARBITRAGE_DIFF
    }
}
