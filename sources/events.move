module perps::events {
    use aptos_framework::event;

    // Event emitted when a position is opened
    #[event]
    public struct PositionOpenedEvent has drop, store {
        market_id: u64,
        trader: address,
        position_id: u64,
        is_long: bool,
        margin: u64,
        leverage: u64,
        notional: u64,
        entry_price: u64,
        fee: u64,
    }

    // Event emitted when a position is closed
    #[event]
    public struct PositionClosedEvent has drop, store {
        market_id: u64,
        trader: address,
        position_id: u64,
        exit_price: u64,
        payout: u64,
        pnl: u64,
        is_profit: bool,
    }

    // Event emitted when a position is liquidated
    #[event]
    public struct PositionLiquidatedEvent has drop, store {
        market_id: u64,
        trader: address,
        liquidator: address,
        position_id: u64,
        liquidation_price: u64,
        reward_to_liquidator: u64,
        value_to_trader: u64,  // Remaining equity returned to liquidated trader
    }

    // Event emitted when LP deposits into vault
    #[event]
    public struct DepositEvent has drop, store {
        market_id: u64,
        lp: address,
        amount: u64,
        shares_minted: u64,
        vault_value: u64,
        total_shares: u64,
    }

    // Event emitted when LP withdraws from vault
    #[event]
    public struct WithdrawEvent has drop, store {
        market_id: u64,
        lp: address,
        shares: u64,
        amount: u64,
        vault_value: u64,
        total_shares: u64,
    }

    // Event emitted when funding is paid
    #[event]
    public struct FundingPaidEvent has drop, store {
        market_id: u64,
        trader: address,
        position_id: u64,
        funding_rate: u64,
        funding_amount: u64,
        is_long: bool,
    }

    // Event emitted when price is updated
    #[event]
    public struct PriceUpdatedEvent has drop, store {
        market_id: u64,
        price: u64,
        timestamp: u64,
        source: address,
    }

    // Event emitted when config is updated
    #[event]
    public struct ConfigUpdatedEvent has drop, store {
        admin: address,
        field: vector<u8>,
        old_value: u64,
        new_value: u64,
    }

    // Event emitted when system is paused/unpaused
    #[event]
    public struct PauseEvent has drop, store {
        admin: address,
        is_paused: bool,
    }

    // Emit functions - must be called from this module where events are defined

    public fun emit_position_opened(
        market_id: u64,
        trader: address,
        position_id: u64,
        is_long: bool,
        margin: u64,
        leverage: u64,
        notional: u64,
        entry_price: u64,
        fee: u64,
    ) {
        event::emit(PositionOpenedEvent {
            market_id,
            trader,
            position_id,
            is_long,
            margin,
            leverage,
            notional,
            entry_price,
            fee,
        });
    }

    public fun emit_position_closed(
        market_id: u64,
        trader: address,
        position_id: u64,
        exit_price: u64,
        payout: u64,
        pnl: u64,
        is_profit: bool,
    ) {
        event::emit(PositionClosedEvent {
            market_id,
            trader,
            position_id,
            exit_price,
            payout,
            pnl,
            is_profit,
        });
    }

    public fun emit_position_liquidated(
        market_id: u64,
        trader: address,
        liquidator: address,
        position_id: u64,
        liquidation_price: u64,
        reward_to_liquidator: u64,
        value_to_trader: u64,
    ) {
        event::emit(PositionLiquidatedEvent {
            market_id,
            trader,
            liquidator,
            position_id,
            liquidation_price,
            reward_to_liquidator,
            value_to_trader,
        });
    }

    public fun emit_deposit(
        market_id: u64,
        lp: address,
        amount: u64,
        shares_minted: u64,
        vault_value: u64,
        total_shares: u64,
    ) {
        event::emit(DepositEvent {
            market_id,
            lp,
            amount,
            shares_minted,
            vault_value,
            total_shares,
        });
    }

    public fun emit_withdraw(
        market_id: u64,
        lp: address,
        shares: u64,
        amount: u64,
        vault_value: u64,
        total_shares: u64,
    ) {
        event::emit(WithdrawEvent {
            market_id,
            lp,
            shares,
            amount,
            vault_value,
            total_shares,
        });
    }

    public fun emit_funding_paid(
        market_id: u64,
        trader: address,
        position_id: u64,
        funding_rate: u64,
        funding_amount: u64,
        is_long: bool,
    ) {
        event::emit(FundingPaidEvent {
            market_id,
            trader,
            position_id,
            funding_rate,
            funding_amount,
            is_long,
        });
    }

    public fun emit_price_updated(
        market_id: u64,
        price: u64,
        timestamp: u64,
        source: address,
    ) {
        event::emit(PriceUpdatedEvent {
            market_id,
            price,
            timestamp,
            source,
        });
    }

    public fun emit_config_updated(
        admin: address,
        field: vector<u8>,
        old_value: u64,
        new_value: u64,
    ) {
        event::emit(ConfigUpdatedEvent {
            admin,
            field,
            old_value,
            new_value,
        });
    }

    public fun emit_pause(
        admin: address,
        is_paused: bool,
    ) {
        event::emit(PauseEvent {
            admin,
            is_paused,
        });
    }
}
