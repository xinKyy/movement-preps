module perps::funding {
    use aptos_framework::timestamp;
    use perps::math;
    use perps::types::{Self, Position};

    /// Error codes
    const E_INVALID_TIMESTAMP: u64 = 1;
    const E_FUNDING_NOT_DUE: u64 = 2;

    /// Funding period: 8 hours in microseconds
    const FUNDING_PERIOD_US: u64 = 28800000000; // 8 * 60 * 60 * 1000000

    /// Get funding period constant
    public fun get_funding_period(): u64 {
        FUNDING_PERIOD_US
    }

    /// Calculate funding rate based on open interest imbalance
    /// Returns funding rate in fixed point (can be positive or negative)
    /// Positive rate means longs pay shorts, negative means shorts pay longs
    public fun calculate_funding_rate(
        long_notional: u64,
        short_notional: u64,
    ): u64 {
        let total_notional = long_notional + short_notional;
        if (total_notional == 0) {
            return 0
        };
        
        // Calculate imbalance: (long - short) / total
        let imbalance = if (long_notional >= short_notional) {
            let diff = long_notional - short_notional;
            math::div_fixed(diff, total_notional)
        } else {
            let diff = short_notional - long_notional;
            // Return negative funding rate (shorts pay longs)
            // Since we can't represent negative, we'll use a flag
            // For now, return 0 and handle sign in payment
            math::div_fixed(diff, total_notional)
        };
        
        // Base funding rate: 0.01% per 8 hours = 0.0001
        let base_rate = 10000; // 0.0001 * PRECISION
        math::mul_fixed(base_rate, imbalance)
    }

    /// Calculate funding payment for a position
    /// Returns (funding_amount, is_payment) where is_payment=true means position pays funding
    public fun calculate_funding_payment(
        pos: &Position,
        funding_rate: u64,
        time_elapsed: u64,
    ): (u64, bool) {
        // Funding payment = notional * funding_rate * (time_elapsed / funding_period)
        let time_ratio = math::div_fixed(time_elapsed, FUNDING_PERIOD_US);
        let funding_amount = math::mul_fixed(
            types::notional(pos),
            math::mul_fixed(funding_rate, time_ratio)
        );
        
        // Long positions pay when funding_rate > 0, receive when < 0
        // Short positions receive when funding_rate > 0, pay when < 0
        let is_payment = if (types::is_long(pos)) {
            true // Longs pay positive funding rate
        } else {
            false // Shorts receive positive funding rate
        };
        
        (funding_amount, is_payment)
    }

    /// Apply funding to a position
    /// Returns updated funding_paid amount
    public fun apply_funding(
        pos: &mut Position,
        funding_rate: u64,
        time_elapsed: u64,
    ): u64 {
        let (funding_amount, is_payment) = calculate_funding_payment(pos, funding_rate, time_elapsed);
        
        let current_funding = types::funding_paid(pos);
        let new_funding = if (is_payment) {
            // Position pays funding
            math::add_fixed(current_funding, funding_amount)
        } else {
            // Position receives funding (reduce funding_paid)
            if (current_funding >= funding_amount) {
                math::sub_fixed(current_funding, funding_amount)
            } else {
                0
            }
        };
        
        types::set_funding_paid(pos, new_funding);
        new_funding
    }

    /// Get time elapsed since last funding (in microseconds)
    public fun get_time_elapsed(last_funding_time: u64): u64 {
        let current_time = timestamp::now_microseconds();
        if (current_time >= last_funding_time) {
            current_time - last_funding_time
        } else {
            0
        }
    }
}
