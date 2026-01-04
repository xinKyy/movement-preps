module perps::position {
    use perps::math;
    use perps::types::{Self, Position, MarketConfig};

    /// Calculate equity = margin + pnl - fees_paid - funding_paid
    /// Returns equity value in fixed point
    public fun equity(pos: &Position, p_now: u64): u64 {
        let (pnl_abs, is_profit) = math::pnl(types::is_long(pos), types::notional(pos), p_now, types::entry_price(pos));
        
        let equity_val = if (is_profit) {
            // Profit: add to margin
            math::add_fixed(types::margin(pos), pnl_abs)
        } else {
            // Loss: subtract from margin (but don't go below 0)
            if (types::margin(pos) >= pnl_abs) {
                math::sub_fixed(types::margin(pos), pnl_abs)
            } else {
                0 // Equity cannot be negative
            }
        };
        
        // Subtract fees and funding
        let after_fees = if (equity_val >= types::fees_paid(pos)) {
            math::sub_fixed(equity_val, types::fees_paid(pos))
        } else {
            0
        };
        
        if (after_fees >= types::funding_paid(pos)) {
            math::sub_fixed(after_fees, types::funding_paid(pos))
        } else {
            0
        }
    }

    /// Calculate margin ratio = equity / notional
    /// Returns margin ratio in fixed point
    public fun margin_ratio(pos: &Position, p_now: u64): u64 {
        let eq = equity(pos, p_now);
        let notional_val = types::notional(pos);
        if (notional_val == 0) {
            0
        } else {
            math::div_fixed(eq, notional_val)
        }
    }

    /// Check if position should be liquidated
    /// Returns true if margin_ratio < maint_mr
    public fun should_liquidate(pos: &Position, p_now: u64, cfg: &MarketConfig): bool {
        let mr = margin_ratio(pos, p_now);
        mr < types::maint_mr(cfg)
    }
}
