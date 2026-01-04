module perps::markets {
    use std::error;
    use std::signer;
    use perps::types::MarketConfig;

    /// Error codes
    const E_MARKET_NOT_FOUND: u64 = 1;
    const E_MARKET_ALREADY_EXISTS: u64 = 2;
    const E_INVALID_MARKET_ID: u64 = 3;
    const E_NOT_AUTHORIZED: u64 = 4;

    /// Market identifier (u64 for simplicity, can be extended to string)
    public struct MarketId has copy, drop, store {
        id: u64,
    }

    /// Market information
    public struct MarketInfo has store, copy, drop {
        market_id: MarketId,
        symbol: vector<u8>,           // e.g., "BTC/USD"
        base_asset: vector<u8>,       // e.g., "BTC"
        quote_asset: vector<u8>,      // e.g., "USD"
        config: MarketConfig,
        is_active: bool,
        settlement_token_id: u64,     // Token used for margin and PnL settlement (e.g., USDT)
    }

    /// Market registry - stores all markets
    public struct MarketRegistry has key {
        markets: std::table::Table<u64, MarketInfo>,
        next_market_id: u64,
    }

    /// Create a new market ID
    public fun create_market_id(id: u64): MarketId {
        MarketId { id }
    }

    /// Get market ID value
    public fun get_market_id_value(market_id: &MarketId): u64 {
        market_id.id
    }

    /// Initialize market registry
    public entry fun initialize(admin: &signer) {
        let admin_addr = signer::address_of(admin);
        assert!(!exists<MarketRegistry>(admin_addr), error::already_exists(E_MARKET_ALREADY_EXISTS));
        
        move_to(admin, MarketRegistry {
            markets: std::table::new(),
            next_market_id: 0,
        });
    }

    /// Register a new market (admin only)
    public fun register_market(
        admin: &signer,
        symbol: vector<u8>,
        base_asset: vector<u8>,
        quote_asset: vector<u8>,
        config: MarketConfig,
        settlement_token_id: u64,
    ): MarketId acquires MarketRegistry {
        let admin_addr = signer::address_of(admin);
        let registry = borrow_global_mut<MarketRegistry>(admin_addr);

        let market_id = MarketId { id: registry.next_market_id };
        let market_info = MarketInfo {
            market_id,
            symbol,
            base_asset,
            quote_asset,
            config,
            is_active: true,
            settlement_token_id,
        };

        std::table::add(&mut registry.markets, market_id.id, market_info);
        registry.next_market_id = registry.next_market_id + 1;

        market_id
    }

    /// Get market info
    public fun get_market_info(admin_addr: address, market_id: MarketId): MarketInfo acquires MarketRegistry {
        let registry = borrow_global<MarketRegistry>(admin_addr);
        assert!(std::table::contains(&registry.markets, market_id.id), error::not_found(E_MARKET_NOT_FOUND));
        *std::table::borrow(&registry.markets, market_id.id)
    }

    /// Check if market exists
    public fun market_exists(admin_addr: address, market_id: MarketId): bool acquires MarketRegistry {
        if (!exists<MarketRegistry>(admin_addr)) {
            return false
        };
        let registry = borrow_global<MarketRegistry>(admin_addr);
        std::table::contains(&registry.markets, market_id.id)
    }

    /// Check if market is active
    public fun is_market_active(admin_addr: address, market_id: MarketId): bool acquires MarketRegistry {
        let market_info = get_market_info(admin_addr, market_id);
        market_info.is_active
    }

    /// Get market config
    public fun get_market_config(admin_addr: address, market_id: MarketId): MarketConfig acquires MarketRegistry {
        let market_info = get_market_info(admin_addr, market_id);
        market_info.config
    }

    /// Update market config (admin only)
    public fun update_market_config(
        admin: &signer,
        market_id: MarketId,
        new_config: MarketConfig,
    ) acquires MarketRegistry {
        let admin_addr = signer::address_of(admin);
        let registry = borrow_global_mut<MarketRegistry>(admin_addr);
        assert!(std::table::contains(&registry.markets, market_id.id), error::not_found(E_MARKET_NOT_FOUND));
        
        let market_info = std::table::borrow_mut(&mut registry.markets, market_id.id);
        market_info.config = new_config;
    }

    /// Activate/deactivate market (admin only)
    public fun set_market_active(
        admin: &signer,
        market_id: MarketId,
        is_active: bool,
    ) acquires MarketRegistry {
        let admin_addr = signer::address_of(admin);
        let registry = borrow_global_mut<MarketRegistry>(admin_addr);
        assert!(std::table::contains(&registry.markets, market_id.id), error::not_found(E_MARKET_NOT_FOUND));
        
        let market_info = std::table::borrow_mut(&mut registry.markets, market_id.id);
        market_info.is_active = is_active;
    }

    /// Get market symbol
    public fun get_market_symbol(admin_addr: address, market_id: MarketId): vector<u8> acquires MarketRegistry {
        let market_info = get_market_info(admin_addr, market_id);
        market_info.symbol
    }

    /// Get base asset
    public fun get_base_asset(admin_addr: address, market_id: MarketId): vector<u8> acquires MarketRegistry {
        let market_info = get_market_info(admin_addr, market_id);
        market_info.base_asset
    }

    /// Get quote asset
    public fun get_quote_asset(admin_addr: address, market_id: MarketId): vector<u8> acquires MarketRegistry {
        let market_info = get_market_info(admin_addr, market_id);
        market_info.quote_asset
    }

    /// Get settlement token ID
    public fun get_settlement_token_id(admin_addr: address, market_id: MarketId): u64 acquires MarketRegistry {
        let market_info = get_market_info(admin_addr, market_id);
        market_info.settlement_token_id
    }
}
