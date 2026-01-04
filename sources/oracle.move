module perps::oracle {
    use std::signer;
    use std::error;
    use aptos_framework::timestamp;
    use perps::events;

    /// Error codes (using 100+ range to avoid conflict with perps module)
    const E_INVALID_PRICE: u64 = 101;
    const E_STALE_PRICE: u64 = 102;
    const E_NOT_AUTHORIZED: u64 = 103;
    const E_ORACLE_NOT_INITIALIZED: u64 = 104;
    const E_MARKET_PRICE_NOT_FOUND: u64 = 105;

    /// Get stale price error code
    public fun get_stale_price_error(): u64 {
        E_STALE_PRICE
    }

    /// Get market price not found error code
    public fun get_market_price_not_found_error(): u64 {
        E_MARKET_PRICE_NOT_FOUND
    }

    /// Maximum price staleness: 5 minutes (in microseconds)
    const MAX_PRICE_AGE_US: u64 = 300000000; // 5 * 60 * 1000000

    /// Price data structure
    public struct PriceData has store, copy, drop {
        price: u64,              // Price in fixed point
        timestamp: u64,          // Timestamp in microseconds
        source: address,         // Price source address
    }

    /// Oracle storage - supports multiple market prices
    public struct Oracle has key {
        market_prices: std::table::Table<u64, PriceData>,  // market_id -> PriceData
        price_updaters: std::table::Table<address, bool>,  // Whitelist of price updaters
        admin: address,
    }

    /// Initialize oracle
    public entry fun initialize(admin: &signer) acquires Oracle {
        let admin_addr = signer::address_of(admin);
        assert!(!exists<Oracle>(admin_addr), error::already_exists(E_ORACLE_NOT_INITIALIZED));

        move_to(admin, Oracle {
            market_prices: std::table::new(),
            price_updaters: std::table::new(),
            admin: admin_addr,
        });

        // Add admin as price updater
        let oracle = borrow_global_mut<Oracle>(admin_addr);
        std::table::add(&mut oracle.price_updaters, admin_addr, true);
    }

    /// Set initial price for a market (called when registering market)
    public entry fun set_market_price(admin: &signer, oracle_addr: address, market_id: u64, price: u64) acquires Oracle {
        let admin_addr = signer::address_of(admin);
        let oracle = borrow_global_mut<Oracle>(oracle_addr);

        // Only admin can set initial price
        assert!(oracle.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        assert!(price > 0, error::invalid_argument(E_INVALID_PRICE));

        let price_data = PriceData {
            price,
            timestamp: timestamp::now_microseconds(),
            source: admin_addr,
        };

        if (std::table::contains(&oracle.market_prices, market_id)) {
            let existing = std::table::borrow_mut(&mut oracle.market_prices, market_id);
            *existing = price_data;
        } else {
            std::table::add(&mut oracle.market_prices, market_id, price_data);
        };
    }

    /// Update price for a specific market (only authorized updaters)
    public entry fun update_price(updater: &signer, oracle_addr: address, market_id: u64, price: u64) acquires Oracle {
        let updater_addr = signer::address_of(updater);
        let oracle = borrow_global_mut<Oracle>(oracle_addr);

        assert!(std::table::contains(&oracle.price_updaters, updater_addr), error::permission_denied(E_NOT_AUTHORIZED));
        assert!(price > 0, error::invalid_argument(E_INVALID_PRICE));
        assert!(std::table::contains(&oracle.market_prices, market_id), error::not_found(E_MARKET_PRICE_NOT_FOUND));

        let current_timestamp = timestamp::now_microseconds();
        let price_data = std::table::borrow_mut(&mut oracle.market_prices, market_id);
        *price_data = PriceData {
            price,
            timestamp: current_timestamp,
            source: updater_addr,
        };

        // Emit price updated event
        events::emit_price_updated(
            market_id,
            price,
            current_timestamp,
            updater_addr,
        );
    }

    /// Get current price for a specific market
    public fun get_price(oracle_addr: address, market_id: u64): (u64, u64) acquires Oracle {
        let oracle = borrow_global<Oracle>(oracle_addr);
        assert!(std::table::contains(&oracle.market_prices, market_id), error::not_found(E_MARKET_PRICE_NOT_FOUND));
        let price_data = std::table::borrow(&oracle.market_prices, market_id);
        (price_data.price, price_data.timestamp)
    }

    /// Get current price with staleness check for a specific market
    public fun get_price_checked(oracle_addr: address, market_id: u64): (u64, bool) acquires Oracle {
        let oracle = borrow_global<Oracle>(oracle_addr);
        assert!(std::table::contains(&oracle.market_prices, market_id), error::not_found(E_MARKET_PRICE_NOT_FOUND));
        let price_data = std::table::borrow(&oracle.market_prices, market_id);
        let current_time = timestamp::now_microseconds();
        let age = if (current_time >= price_data.timestamp) {
            current_time - price_data.timestamp
        } else {
            0
        };
        let is_stale = age > MAX_PRICE_AGE_US;
        (price_data.price, is_stale)
    }

    /// Check if market price exists
    public fun market_price_exists(oracle_addr: address, market_id: u64): bool acquires Oracle {
        if (!exists<Oracle>(oracle_addr)) {
            return false
        };
        let oracle = borrow_global<Oracle>(oracle_addr);
        std::table::contains(&oracle.market_prices, market_id)
    }

    /// Add price updater (admin only)
    public entry fun add_price_updater(admin: &signer, oracle_addr: address, updater: address) acquires Oracle {
        let admin_addr = signer::address_of(admin);
        let oracle = borrow_global_mut<Oracle>(oracle_addr);
        assert!(oracle.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));

        if (!std::table::contains(&oracle.price_updaters, updater)) {
            std::table::add(&mut oracle.price_updaters, updater, true);
        };
    }

    /// Remove price updater (admin only)
    public entry fun remove_price_updater(admin: &signer, oracle_addr: address, updater: address) acquires Oracle {
        let admin_addr = signer::address_of(admin);
        let oracle = borrow_global_mut<Oracle>(oracle_addr);
        assert!(oracle.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));

        if (std::table::contains(&oracle.price_updaters, updater)) {
            std::table::remove(&mut oracle.price_updaters, updater);
        };
    }

    /// Check if price is stale for a specific market
    public fun is_price_stale(oracle_addr: address, market_id: u64): bool acquires Oracle {
        let oracle = borrow_global<Oracle>(oracle_addr);
        if (!std::table::contains(&oracle.market_prices, market_id)) {
            return true
        };
        let price_data = std::table::borrow(&oracle.market_prices, market_id);
        let current_time = timestamp::now_microseconds();
        let age = if (current_time >= price_data.timestamp) {
            current_time - price_data.timestamp
        } else {
            0
        };
        age > MAX_PRICE_AGE_US
    }
}
