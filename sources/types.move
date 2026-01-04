module perps::types {
    /// Error codes
    const E_INVALID_DIRECTION: u64 = 1;
    const E_INVALID_LEVERAGE: u64 = 2;
    const E_INVALID_MARGIN: u64 = 3;
    const E_INVALID_PRICE: u64 = 4;

    /// Position direction: Long = true, Short = false
    public struct Position has store, copy, drop {
        is_long: bool,           // true = long, false = short
        margin: u64,             // Margin amount (fixed point)
        leverage: u64,           // Leverage (fixed point, e.g., 10 * PRECISION)
        notional: u64,           // Notional value (fixed point)
        entry_price: u64,        // Entry price (fixed point)
        fees_paid: u64,          // Fees paid (fixed point)
        funding_paid: u64,       // Funding paid (fixed point)
    }

    /// Market configuration
    public struct MarketConfig has store, copy, drop {
        max_leverage: u64,        // Maximum leverage (fixed point)
        init_mr: u64,            // Initial margin ratio (fixed point, e.g., 0.10 * PRECISION)
        maint_mr: u64,           // Maintenance margin ratio (fixed point, e.g., 0.0625 * PRECISION)
        fee_rate: u64,           // Fee rate (fixed point, e.g., 0.001 * PRECISION)
        liq_reward_rate: u64,    // Liquidation reward rate (fixed point, e.g., 0.05 * PRECISION)
        max_open_interest: u64,  // Maximum open interest per side (fixed point, 0 = unlimited)
    }

    /// Create a new position
    public fun create_position(
        is_long: bool,
        margin: u64,
        leverage: u64,
        notional: u64,
        entry_price: u64,
        fees_paid: u64,
        funding_paid: u64,
    ): Position {
        Position {
            is_long,
            margin,
            leverage,
            notional,
            entry_price,
            fees_paid,
            funding_paid,
        }
    }

    /// Create default market config
    public fun create_default_config(): MarketConfig {
        MarketConfig {
            max_leverage: 10000000000,  // 100.0 * PRECISION
            init_mr: 10000000,         // 0.10 * PRECISION
            maint_mr: 6250000,        // 0.0625 * PRECISION
            fee_rate: 100000,         // 0.001 * PRECISION
            liq_reward_rate: 5000000, // 0.05 * PRECISION
            max_open_interest: 0,     // 0 = unlimited
        }
    }

    /// Create custom market config
    public fun create_market_config(
        max_leverage: u64,
        init_mr: u64,
        maint_mr: u64,
        fee_rate: u64,
        liq_reward_rate: u64,
    ): MarketConfig {
        MarketConfig {
            max_leverage,
            init_mr,
            maint_mr,
            fee_rate,
            liq_reward_rate,
            max_open_interest: 0,  // Default to unlimited
        }
    }

    /// Create custom market config with open interest limit
    public fun create_market_config_with_oi(
        max_leverage: u64,
        init_mr: u64,
        maint_mr: u64,
        fee_rate: u64,
        liq_reward_rate: u64,
        max_open_interest: u64,
    ): MarketConfig {
        MarketConfig {
            max_leverage,
            init_mr,
            maint_mr,
            fee_rate,
            liq_reward_rate,
            max_open_interest,
        }
    }

    /// Getters for Position
    public fun is_long(pos: &Position): bool { pos.is_long }
    public fun margin(pos: &Position): u64 { pos.margin }
    public fun leverage(pos: &Position): u64 { pos.leverage }
    public fun notional(pos: &Position): u64 { pos.notional }
    public fun entry_price(pos: &Position): u64 { pos.entry_price }
    public fun fees_paid(pos: &Position): u64 { pos.fees_paid }
    public fun funding_paid(pos: &Position): u64 { pos.funding_paid }

    /// Setters for Position
    public fun set_funding_paid(pos: &mut Position, value: u64) { pos.funding_paid = value }

    /// Getters for MarketConfig
    public fun max_leverage(cfg: &MarketConfig): u64 { cfg.max_leverage }
    public fun init_mr(cfg: &MarketConfig): u64 { cfg.init_mr }
    public fun maint_mr(cfg: &MarketConfig): u64 { cfg.maint_mr }
    public fun fee_rate(cfg: &MarketConfig): u64 { cfg.fee_rate }
    public fun liq_reward_rate(cfg: &MarketConfig): u64 { cfg.liq_reward_rate }
    public fun max_open_interest(cfg: &MarketConfig): u64 { cfg.max_open_interest }

    /// Setters for MarketConfig
    public fun set_max_leverage(cfg: &mut MarketConfig, value: u64) { cfg.max_leverage = value }
    public fun set_init_mr(cfg: &mut MarketConfig, value: u64) { cfg.init_mr = value }
    public fun set_maint_mr(cfg: &mut MarketConfig, value: u64) { cfg.maint_mr = value }
    public fun set_fee_rate(cfg: &mut MarketConfig, value: u64) { cfg.fee_rate = value }
    public fun set_liq_reward_rate(cfg: &mut MarketConfig, value: u64) { cfg.liq_reward_rate = value }
    public fun set_max_open_interest(cfg: &mut MarketConfig, value: u64) { cfg.max_open_interest = value }
}
