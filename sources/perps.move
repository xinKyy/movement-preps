module perps::perps {
    use std::signer;
    use std::error;
    use aptos_framework::event;
    use perps::math;
    use perps::types::{Self, Position};
    use perps::position;
    use perps::events;
    use perps::oracle;
    use perps::funding;
    use perps::admin;
    use perps::markets::{Self, MarketId};
    use perps::arbitrage;
    use perps::fa_vault;

    /// Error codes
    const E_NOT_AUTHORIZED: u64 = 3;
    const E_INVALID_AMOUNT: u64 = 1;
    const E_INSUFFICIENT_SHARES: u64 = 2;
    const E_INSUFFICIENT_VALUE: u64 = 3;
    const E_MARKET_NOT_FOUND: u64 = 4;
    const E_MARKET_INACTIVE: u64 = 5;
    const E_UNSUPPORTED_TOKEN: u64 = 6;
    const E_INSUFFICIENT_BALANCE: u64 = 7;
    const E_STALE_PRICE: u64 = 8;
    const E_EXCEEDS_OPEN_INTEREST: u64 = 9;
    const E_SLIPPAGE_EXCEEDED: u64 = 10;
    const E_NOT_POSITION_OWNER: u64 = 11;
    const E_VAULT_NOT_INITIALIZED: u64 = 12;
    const E_POSITION_NOT_FOUND: u64 = 13;

    /// Token price type constants
    const PRICE_TYPE_STABLECOIN: u8 = 0;  // Fixed 1 USD
    const PRICE_TYPE_ORACLE: u8 = 1;       // Use oracle price

    /// Fixed stablecoin price (1 USD in fixed point, PRECISION = 1e8)
    const STABLECOIN_PRICE: u64 = 100000000;

    /// Vault data (stored in table)
    public struct VaultData has store, copy, drop {
        value: u64,              // Total value in vault (fixed point) - for share calculation
        total_shares: u64,       // Total shares (fixed point)
    }

    /// Token balances for a market vault - dynamic per token_id
    /// Key: (market_id, token_id) encoded as u128
    public struct MarketTokenBalances has key {
        balances: std::table::Table<u128, u64>,  // (market_id << 64 | token_id) -> balance
    }

    /// Market vaults storage - maps market_id to vault data
    public struct MarketVaults has key {
        vaults: std::table::Table<u64, VaultData>,  // market_id -> vault data
    }

    /// Registered token info
    public struct TokenInfo has store, copy, drop {
        metadata_addr: address,  // FA metadata object address
        symbol: vector<u8>,      // e.g., b"USDT", b"USDC", b"MOVE"
        decimals: u8,
        is_active: bool,
        price_type: u8,          // 0 = stablecoin (fixed 1 USD), 1 = oracle price
        oracle_market_id: u64,   // market_id for oracle price (only used if price_type = 1)
    }

    /// Token registry - dynamic token management
    public struct TokenRegistry has key {
        tokens: std::table::Table<u64, TokenInfo>,  // token_id -> TokenInfo
        next_token_id: u64,
        symbol_to_id: std::table::Table<vector<u8>, u64>,  // symbol -> token_id
    }

    /// User shares per token - dynamic
    /// Key: (market_id, token_id) encoded as u128
    public struct UserShares has key {
        shares: std::table::Table<u128, u64>,  // (market_id << 64 | token_id) -> shares
    }

    /// Position data per market - stored in table (has store, not key)
    public struct MarketPositionData has store {
        positions: std::table::Table<u64, Position>,
        next_position_id: u64,
    }

    /// Market position stores registry - maps market_id to position data
    /// Each market has its own independent position_id counter
    public struct MarketPositionStores has key {
        stores: std::table::Table<u64, MarketPositionData>,  // market_id -> position data
    }

    /// Open interest data for a market
    public struct OpenInterestData has store, copy, drop {
        long_oi: u64,   // Total long open interest (notional value)
        short_oi: u64,  // Total short open interest (notional value)
    }

    /// Market open interest storage - maps market_id to OI data
    public struct MarketOpenInterest has key {
        oi_data: std::table::Table<u64, OpenInterestData>,  // market_id -> OI data
    }

    /// Position ownership tracking - maps (market_id, position_id) to owner address
    /// Key: (market_id << 32 | position_id)
    public struct PositionOwners has key {
        owners: std::table::Table<u64, address>,  // (market_id << 32 | position_id) -> owner
    }

    /// Event handles for emitting events
    /// Note: Event handles will be initialized lazily when first event is emitted
    public struct EventHandleStore has key {
        position_opened_handle: event::EventHandle<events::PositionOpenedEvent>,
        position_closed_handle: event::EventHandle<events::PositionClosedEvent>,
        position_liquidated_handle: event::EventHandle<events::PositionLiquidatedEvent>,
        deposit_handle: event::EventHandle<events::DepositEvent>,
        withdraw_handle: event::EventHandle<events::WithdrawEvent>,
        funding_paid_handle: event::EventHandle<events::FundingPaidEvent>,
    }

    /// Initialize the perps system
    public fun initialize(admin: &signer) {
        let admin_addr = signer::address_of(admin);

        // Initialize admin config
        admin::initialize(admin);

        // Initialize oracle (no initial price - each market sets its own)
        oracle::initialize(admin);

        // Initialize market registry
        markets::initialize(admin);

        // Initialize market vaults storage
        if (!exists<MarketVaults>(admin_addr)) {
            move_to(admin, MarketVaults {
                vaults: std::table::new(),
            });
        };

        // Initialize token registry
        if (!exists<TokenRegistry>(admin_addr)) {
            move_to(admin, TokenRegistry {
                tokens: std::table::new(),
                next_token_id: 0,
                symbol_to_id: std::table::new(),
            });
        };

        // Initialize market token balances
        if (!exists<MarketTokenBalances>(admin_addr)) {
            move_to(admin, MarketTokenBalances {
                balances: std::table::new(),
            });
        };

        // Initialize market position stores storage
        if (!exists<MarketPositionStores>(admin_addr)) {
            move_to(admin, MarketPositionStores {
                stores: std::table::new(),
            });
        };

        // Initialize market open interest storage
        if (!exists<MarketOpenInterest>(admin_addr)) {
            move_to(admin, MarketOpenInterest {
                oi_data: std::table::new(),
            });
        };

        // Initialize position owners storage
        if (!exists<PositionOwners>(admin_addr)) {
            move_to(admin, PositionOwners {
                owners: std::table::new(),
            });
        };
    }

    /// Initialize FA vault for real Fungible Asset support
    /// Call this after initialize() to enable real FA token operations
    public fun initialize_fa(admin: &signer) {
        fa_vault::initialize(admin);
    }

    /// Entry function to initialize FA vault
    public entry fun initialize_fa_entry(admin: &signer) {
        initialize_fa(admin);
    }

    /// Check if FA vault is initialized for an admin
    public fun is_fa_enabled(admin_addr: address): bool {
        fa_vault::is_initialized(admin_addr)
    }

    /// Get vault address (FA vault's resource account or admin address for mock)
    public fun get_vault_addr(admin_addr: address): address {
        if (fa_vault::is_initialized(admin_addr)) {
            fa_vault::get_vault_address(admin_addr)
        } else {
            admin_addr
        }
    }

    fun token_deposit(
        admin_addr: address,
        from: &signer,
        token_id: u64,
        amount: u64,
    ) acquires TokenRegistry {
          // Use real FA
          let token_info = get_token_info(admin_addr, token_id);
          fa_vault::deposit_fa(admin_addr, from, token_info.metadata_addr, amount);
    }

    fun token_withdraw(
        admin_addr: address,
        to: address,
        token_id: u64,
        amount: u64,
    ) acquires TokenRegistry {
        // Use real FA
        let token_info = get_token_info(admin_addr, token_id);
        fa_vault::withdraw_fa(admin_addr, to, token_info.metadata_addr, amount);
    }

    fun token_transfer_internal(
        admin_addr: address,
        to: address,
        token_id: u64,
        amount: u64,
    ) acquires TokenRegistry {
        // Use real FA
        let token_info = get_token_info(admin_addr, token_id);
        fa_vault::transfer_fa(admin_addr, admin_addr, to, token_info.metadata_addr, amount);
    }

    fun register_token_internal(
        admin: &signer,
        metadata_addr: address,
        symbol: vector<u8>,
        decimals: u8,
        price_type: u8,
        oracle_market_id: u64,
    ) acquires TokenRegistry {
        let admin_addr = signer::address_of(admin);
        let registry = borrow_global_mut<TokenRegistry>(admin_addr);

        // Check symbol not already registered
        assert!(!std::table::contains(&registry.symbol_to_id, symbol), error::already_exists(E_UNSUPPORTED_TOKEN));

        let token_id = registry.next_token_id;
        let token_info = TokenInfo {
            metadata_addr,
            symbol,
            decimals,
            is_active: true,
            price_type,
            oracle_market_id,
        };

        std::table::add(&mut registry.tokens, token_id, token_info);
        std::table::add(&mut registry.symbol_to_id, symbol, token_id);
        registry.next_token_id = token_id + 1;
    }

    /// Register a stablecoin (fixed 1 USD price)
    /// Used for USDT, USDC, etc.
    public entry fun register_stablecoin(
        admin: &signer,
        metadata_addr: address,
        symbol: vector<u8>,
        decimals: u8,
    ) acquires TokenRegistry {
        register_token_internal(admin, metadata_addr, symbol, decimals, PRICE_TYPE_STABLECOIN, 0);
    }

    /// Register an oracle-priced token (uses market oracle price)
    /// Used for MOVE and other non-stablecoin tokens
    public entry fun register_oracle_token(
        admin: &signer,
        metadata_addr: address,
        symbol: vector<u8>,
        decimals: u8,
        oracle_market_id: u64,
    ) acquires TokenRegistry {
        register_token_internal(admin, metadata_addr, symbol, decimals, PRICE_TYPE_ORACLE, oracle_market_id);
    }

    /// Legacy register_token function (defaults to stablecoin for backward compatibility)
    public entry fun register_token(
        admin: &signer,
        metadata_addr: address,
        symbol: vector<u8>,
        decimals: u8,
    ) acquires TokenRegistry {
        register_stablecoin(admin, metadata_addr, symbol, decimals);
    }

    /// Deactivate a token (admin only) - tokens can't be fully removed to preserve history
    public entry fun deactivate_token(
        admin: &signer,
        token_id: u64,
    ) acquires TokenRegistry {
        let admin_addr = signer::address_of(admin);
        let registry = borrow_global_mut<TokenRegistry>(admin_addr);
        assert!(std::table::contains(&registry.tokens, token_id), error::not_found(E_UNSUPPORTED_TOKEN));

        let token_info = std::table::borrow_mut(&mut registry.tokens, token_id);
        token_info.is_active = false;
    }

    /// Reactivate a token (admin only)
    public entry fun reactivate_token(
        admin: &signer,
        token_id: u64,
    ) acquires TokenRegistry {
        let admin_addr = signer::address_of(admin);
        let registry = borrow_global_mut<TokenRegistry>(admin_addr);
        assert!(std::table::contains(&registry.tokens, token_id), error::not_found(E_UNSUPPORTED_TOKEN));

        let token_info = std::table::borrow_mut(&mut registry.tokens, token_id);
        token_info.is_active = true;
    }

    /// Update token metadata address (admin only) - for upgrades
    public entry fun update_token_metadata(
        admin: &signer,
        token_id: u64,
        new_metadata_addr: address,
    ) acquires TokenRegistry {
        let admin_addr = signer::address_of(admin);
        let registry = borrow_global_mut<TokenRegistry>(admin_addr);
        assert!(std::table::contains(&registry.tokens, token_id), error::not_found(E_UNSUPPORTED_TOKEN));

        let token_info = std::table::borrow_mut(&mut registry.tokens, token_id);
        token_info.metadata_addr = new_metadata_addr;
    }

    /// Get token info by token_id
    public fun get_token_info(admin_addr: address, token_id: u64): TokenInfo acquires TokenRegistry {
        let registry = borrow_global<TokenRegistry>(admin_addr);
        assert!(std::table::contains(&registry.tokens, token_id), error::not_found(E_UNSUPPORTED_TOKEN));
        *std::table::borrow(&registry.tokens, token_id)
    }

    /// Get token_id by symbol
    public fun get_token_id_by_symbol(admin_addr: address, symbol: vector<u8>): u64 acquires TokenRegistry {
        let registry = borrow_global<TokenRegistry>(admin_addr);
        assert!(std::table::contains(&registry.symbol_to_id, symbol), error::not_found(E_UNSUPPORTED_TOKEN));
        *std::table::borrow(&registry.symbol_to_id, symbol)
    }

    /// Check if token is active
    public fun is_token_active(admin_addr: address, token_id: u64): bool acquires TokenRegistry {
        let registry = borrow_global<TokenRegistry>(admin_addr);
        if (!std::table::contains(&registry.tokens, token_id)) {
            return false
        };
        let token_info = std::table::borrow(&registry.tokens, token_id);
        token_info.is_active
    }

    /// Get token price in USD (fixed point)
    /// For stablecoins: returns fixed 1 USD (STABLECOIN_PRICE)
    /// For oracle tokens: returns current oracle price for the associated market
    public fun get_token_price(admin_addr: address, token_id: u64): u64 acquires TokenRegistry {
        let token_info = get_token_info(admin_addr, token_id);
        if (token_info.price_type == PRICE_TYPE_STABLECOIN) {
            STABLECOIN_PRICE
        } else {
            let (price, _) = oracle::get_price(admin_addr, token_info.oracle_market_id);
            price
        }
    }

    /// Get token price with staleness check
    /// Returns (price, is_stale)
    public fun get_token_price_checked(admin_addr: address, token_id: u64): (u64, bool) acquires TokenRegistry {
        let token_info = get_token_info(admin_addr, token_id);
        if (token_info.price_type == PRICE_TYPE_STABLECOIN) {
            (STABLECOIN_PRICE, false)  // Stablecoins are never stale
        } else {
            oracle::get_price_checked(admin_addr, token_info.oracle_market_id)
        }
    }

    /// Helper: encode market_id and token_id into u128 key
    fun encode_balance_key(market_id: u64, token_id: u64): u128 {
        ((market_id as u128) << 64) | (token_id as u128)
    }

    /// Helper: encode market_id and position_id into u64 key for position ownership
    /// Assumes position_id < 2^32 (4 billion positions per market)
    fun encode_position_key(market_id: u64, position_id: u64): u64 {
        (market_id << 32) | (position_id & 0xFFFFFFFF)
    }

    /// Register a new market (admin only)
    /// Each market gets its own vault and position store at admin address
    /// In production, each market should have its own account address for better isolation
    public fun register_market(
        admin: &signer,
        symbol: vector<u8>,
        base_asset: vector<u8>,
        quote_asset: vector<u8>,
        config: types::MarketConfig,
        initial_price: u64,
        settlement_token_id: u64,
    ): MarketId acquires MarketVaults, MarketPositionStores, MarketOpenInterest {
        let admin_addr = signer::address_of(admin);

        // Register market in registry with settlement token
        let market_id = markets::register_market(admin, symbol, base_asset, quote_asset, config, settlement_token_id);
        let market_id_value = markets::get_market_id_value(&market_id);

        // Set initial price for this market in oracle
        oracle::set_market_price(admin, admin_addr, market_id_value, initial_price);
        
        // Create vault for this market
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            if (!std::table::contains(&market_vaults.vaults, market_id_value)) {
                std::table::add(&mut market_vaults.vaults, market_id_value, VaultData {
                    value: 0,
                    total_shares: 0,
                });
            };
            // Note: Token balances are initialized dynamically in MarketTokenBalances
            // when first deposit is made for each (market_id, token_id) pair
        };
        
        // Create position data for this market (each market has independent position_id counter)
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            if (!std::table::contains(&market_stores.stores, market_id_value)) {
                std::table::add(&mut market_stores.stores, market_id_value, MarketPositionData {
                    positions: std::table::new(),
                    next_position_id: 0,
                });
            };
        };

        // Initialize open interest for this market
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            if (!std::table::contains(&market_oi.oi_data, market_id_value)) {
                std::table::add(&mut market_oi.oi_data, market_id_value, OpenInterestData {
                    long_oi: 0,
                    short_oi: 0,
                });
            };
        };

        market_id
    }

    // Note: get_vault_mut is inlined at call sites because Move doesn't allow
    // returning mutable references to global resources obtained via table lookups

    /// Get vault data for a market (immutable) - returns by value since VaultData has copy
    fun get_vault(admin_addr: address, market_id: MarketId): VaultData acquires MarketVaults {
        let market_vaults = borrow_global<MarketVaults>(admin_addr);
        let market_id_value = markets::get_market_id_value(&market_id);
        assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
        *std::table::borrow(&market_vaults.vaults, market_id_value)
    }

    // Note: Position data is now stored directly in MarketPositionStores table
    // Each market has its own MarketPositionData with independent position_id counter

    /// Deposit into vault for a specific market
    public fun deposit(account: &signer, market_id: MarketId, amount: u64) acquires MarketVaults, MarketTokenBalances, TokenRegistry {
        use std::error;
        assert!(amount > 0, error::invalid_argument(E_INVALID_AMOUNT));

        let account_addr = signer::address_of(account);
        let market_id_value = markets::get_market_id_value(&market_id);

        // Use default settlement token (token_id 0)
        let settlement_token_id: u64 = 0;

        // Transfer tokens from depositor to vault (uses FA if initialized, otherwise mock_fusd)
        // Note: For LP deposits, account_addr is both the depositor and vault owner
        token_deposit(account_addr, account, settlement_token_id, amount);

        // Update vault value and shares
        let minted: u64;
        {
            let market_vaults = borrow_global_mut<MarketVaults>(account_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            let total_shares_val = vault.total_shares;
            minted = if (total_shares_val == 0) {
                amount
            } else {
                if (vault.value == 0) {
                    amount
                } else {
                    let total_shares_u128 = (total_shares_val as u128);
                    let amount_u128 = (amount as u128);
                    let vault_value_u128 = (vault.value as u128);
                    let minted_val = total_shares_u128 * amount_u128 / vault_value_u128;
                    (minted_val as u64)
                }
            };
            vault.value = math::add_fixed(vault.value, amount);
            vault.total_shares = math::add_fixed(total_shares_val, minted);
        };

        // Update settlement token balance (use token_id 0 as default FUSD)
        {
            let settlement_token_id: u64 = 0;
            let balance_key = encode_balance_key(market_id_value, settlement_token_id);
            let token_balances = borrow_global_mut<MarketTokenBalances>(account_addr);
            if (!std::table::contains(&token_balances.balances, balance_key)) {
                std::table::add(&mut token_balances.balances, balance_key, 0);
            };
            let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
            *balance = *balance + amount;
        };

        // Get vault values for event
        let (vault_value_for_event, total_shares_for_event) = {
            let market_vaults = borrow_global<MarketVaults>(account_addr);
            let vault = std::table::borrow(&market_vaults.vaults, market_id_value);
            (vault.value, vault.total_shares)
        };

        // Emit deposit event
        events::emit_deposit(
            market_id_value,
            account_addr,
            amount,
            minted,
            vault_value_for_event,
            total_shares_for_event,
        );
    }

    /// Deposit into vault (backward compatibility - uses default market)
    public fun deposit_legacy(account: &signer, amount: u64) acquires MarketVaults, MarketTokenBalances, TokenRegistry {
        // For backward compatibility, use market_id 0 as default
        let default_market_id = markets::create_market_id(0);
        deposit(account, default_market_id, amount);
    }

    /// Withdraw from vault for a specific market
    public fun withdraw(account: &signer, market_id: MarketId, shares: u64): u64 acquires MarketVaults {
        use std::error;
        assert!(shares > 0, error::invalid_argument(E_INVALID_AMOUNT));
        
        let account_addr = signer::address_of(account);
        let market_vaults = borrow_global_mut<MarketVaults>(account_addr);
        let market_id_value = markets::get_market_id_value(&market_id);
        assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
        let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
        let total_shares_val = vault.total_shares;
        assert!(total_shares_val > 0, error::invalid_state(E_INSUFFICIENT_SHARES));
        assert!(shares <= total_shares_val, error::invalid_state(E_INSUFFICIENT_SHARES));
        let vault_value = vault.value;
        // Calculate amount: amount = vault_value * shares / total_shares_val
        // Since all values are in fixed point, we need to handle division properly
        // amount = (vault_value * shares) / total_shares_val
        let vault_value_u128 = (vault_value as u128);
        let shares_u128 = (shares as u128);
        let total_shares_u128 = (total_shares_val as u128);
        let amount = vault_value_u128 * shares_u128 / total_shares_u128;
        let amount_u64 = (amount as u64);
        assert!(amount_u64 <= vault_value, error::invalid_state(E_INSUFFICIENT_VALUE));
        vault.value = math::sub_fixed(vault_value, amount_u64);
        vault.total_shares = math::sub_fixed(total_shares_val, shares);
        
        // Store values for event emission
        let final_vault_value = vault.value;
        let final_total_shares = vault.total_shares;

        // Emit withdraw event
        events::emit_withdraw(
            market_id_value,
            account_addr,
            shares,
            amount_u64,
            final_vault_value,
            final_total_shares,
        );
        
        amount_u64
    }

    /// Withdraw from vault (backward compatibility - uses default market)
    public fun withdraw_legacy(account: &signer, shares: u64): u64 acquires MarketVaults {
        // For backward compatibility, use market_id 0 as default
        let default_market_id = markets::create_market_id(0);
        withdraw(account, default_market_id, shares)
    }

    // ============================================
    // Vault USD Value Calculation
    // ============================================

    /// Calculate total vault value in USD for a specific market
    /// Iterates through all registered tokens and calculates weighted USD value
    /// Note: This function has O(n) complexity where n = number of registered tokens
    public fun calculate_vault_usd_value(admin_addr: address, market_id_val: u64): u64 acquires TokenRegistry, MarketTokenBalances {
        if (!exists<TokenRegistry>(admin_addr)) {
            return 0
        };

        let registry = borrow_global<TokenRegistry>(admin_addr);
        let token_count = registry.next_token_id;

        if (token_count == 0) {
            return 0
        };

        let total_usd_value: u128 = 0;
        let i: u64 = 0;

        while (i < token_count) {
            // Get token balance for this market
            let balance_key = encode_balance_key(market_id_val, i);
            let token_balance = if (exists<MarketTokenBalances>(admin_addr)) {
                let token_balances = borrow_global<MarketTokenBalances>(admin_addr);
                if (std::table::contains(&token_balances.balances, balance_key)) {
                    *std::table::borrow(&token_balances.balances, balance_key)
                } else {
                    0
                }
            } else {
                0
            };

            if (token_balance > 0) {
                // Get token info for price
                let token_info = *std::table::borrow(&registry.tokens, i);

                // Get price based on token type
                let price = if (token_info.price_type == PRICE_TYPE_STABLECOIN) {
                    STABLECOIN_PRICE
                } else {
                    let (oracle_price, _) = oracle::get_price(admin_addr, token_info.oracle_market_id);
                    oracle_price
                };

                // Calculate USD value: balance * price / PRECISION
                // Use u128 to avoid overflow
                let balance_u128 = (token_balance as u128);
                let price_u128 = (price as u128);
                let token_usd_value = balance_u128 * price_u128 / (STABLECOIN_PRICE as u128);

                total_usd_value = total_usd_value + token_usd_value;
            };

            i = i + 1;
        };

        (total_usd_value as u64)
    }

    /// Refresh vault value based on current token balances and prices
    /// Updates the vault.value field with calculated USD value
    public entry fun refresh_vault_value_entry(
        _caller: &signer,
        admin_addr: address,
        market_id_val: u64,
    ) acquires TokenRegistry, MarketVaults, MarketTokenBalances {
        let usd_value = calculate_vault_usd_value(admin_addr, market_id_val);

        let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
        assert!(std::table::contains(&market_vaults.vaults, market_id_val), error::not_found(E_MARKET_NOT_FOUND));

        let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_val);
        vault.value = usd_value;
    }

    // ============================================
    // Fungible Asset deposit/withdraw functions
    // ============================================

    /// Deposit FA token into vault (dynamic token support)
    /// Uses USD value for share calculation (price-weighted)
    public entry fun deposit_fa(
        account: &signer,
        admin_addr: address,
        market_id_val: u64,
        token_id: u64,
        amount: u64,
    ) acquires TokenRegistry, MarketVaults, MarketTokenBalances, UserShares {
        assert!(amount > 0, error::invalid_argument(E_INVALID_AMOUNT));

        let account_addr = signer::address_of(account);

        // Verify token is active
        assert!(is_token_active(admin_addr, token_id), error::invalid_state(E_UNSUPPORTED_TOKEN));

        // Get token price and check staleness
        let (price, is_stale) = get_token_price_checked(admin_addr, token_id);
        assert!(!is_stale, error::invalid_state(E_STALE_PRICE));

        // Calculate USD value of deposit: amount * price / PRECISION
        let amount_u128 = (amount as u128);
        let price_u128 = (price as u128);
        let usd_value_u128 = amount_u128 * price_u128 / (STABLECOIN_PRICE as u128);
        let usd_value = (usd_value_u128 as u64);

        // Transfer tokens from user to vault (uses FA if initialized, otherwise mock_fusd)
        token_deposit(admin_addr, account, token_id, amount);

        // Calculate minted shares based on USD value
        let minted: u64;
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_val), error::not_found(E_MARKET_NOT_FOUND));

            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_val);
            let total_shares_val = vault.total_shares;
            minted = if (total_shares_val == 0) {
                usd_value  // First deposit: shares = USD value
            } else {
                if (vault.value == 0) {
                    usd_value
                } else {
                    // shares = total_shares * usd_value / vault_value
                    let total_shares_u128 = (total_shares_val as u128);
                    let vault_value_u128 = (vault.value as u128);
                    let minted_val = total_shares_u128 * usd_value_u128 / vault_value_u128;
                    (minted_val as u64)
                }
            };
            // Update vault value with USD value
            vault.value = math::add_fixed(vault.value, usd_value);
            vault.total_shares = math::add_fixed(total_shares_val, minted);
        };

        // Update token balances (track raw token amount for withdrawals)
        {
            let balance_key = encode_balance_key(market_id_val, token_id);
            let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
            if (!std::table::contains(&token_balances.balances, balance_key)) {
                std::table::add(&mut token_balances.balances, balance_key, 0);
            };
            let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
            *balance = *balance + amount;
        };

        // Initialize user shares if needed
        if (!exists<UserShares>(account_addr)) {
            move_to(account, UserShares {
                shares: std::table::new(),
            });
        };

        // Update user share info (shares are per market, not per token)
        // Note: We track shares per (market_id, token_id) to know which token to withdraw
        let share_key = encode_balance_key(market_id_val, token_id);
        let user_shares = borrow_global_mut<UserShares>(account_addr);
        if (!std::table::contains(&user_shares.shares, share_key)) {
            std::table::add(&mut user_shares.shares, share_key, 0);
        };
        let user_share = std::table::borrow_mut(&mut user_shares.shares, share_key);
        *user_share = *user_share + minted;
    }

    /// Withdraw FA token from vault (dynamic token support)
    /// Uses USD value for share calculation, converts to token amount at current price
    /// User requests withdrawal, admin processes actual token transfer
    public entry fun withdraw_fa(
        account: &signer,
        admin_addr: address,
        market_id_val: u64,
        token_id: u64,
        shares: u64,
    ) acquires TokenRegistry, MarketVaults, MarketTokenBalances, UserShares {
        assert!(shares > 0, error::invalid_argument(E_INVALID_AMOUNT));

        // Verify token is registered (can be inactive for withdrawals)
        let _token_info = get_token_info(admin_addr, token_id);

        // Get token price for conversion (allow inactive tokens for withdrawals)
        let price = get_token_price(admin_addr, token_id);
        assert!(price > 0, error::invalid_state(E_STALE_PRICE));

        let account_addr = signer::address_of(account);

        // Check user has enough shares
        let share_key = encode_balance_key(market_id_val, token_id);
        assert!(exists<UserShares>(account_addr), error::invalid_state(E_INSUFFICIENT_SHARES));
        let user_shares = borrow_global_mut<UserShares>(account_addr);
        assert!(std::table::contains(&user_shares.shares, share_key), error::invalid_state(E_INSUFFICIENT_SHARES));
        let user_share = std::table::borrow_mut(&mut user_shares.shares, share_key);
        assert!(shares <= *user_share, error::invalid_state(E_INSUFFICIENT_SHARES));

        // Calculate USD value of shares and convert to token amount
        let usd_value: u64;
        let token_amount: u64;
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_val), error::not_found(E_MARKET_NOT_FOUND));

            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_val);
            let total_shares_val = vault.total_shares;
            assert!(total_shares_val > 0, error::invalid_state(E_INSUFFICIENT_SHARES));

            // Calculate USD value: usd_value = vault.value * shares / total_shares
            let vault_value_u128 = (vault.value as u128);
            let shares_u128 = (shares as u128);
            let total_shares_u128 = (total_shares_val as u128);
            let usd_value_u128 = vault_value_u128 * shares_u128 / total_shares_u128;
            usd_value = (usd_value_u128 as u64);

            // Convert USD value to token amount: token_amount = usd_value * PRECISION / price
            let price_u128 = (price as u128);
            let token_amount_u128 = usd_value_u128 * (STABLECOIN_PRICE as u128) / price_u128;
            token_amount = (token_amount_u128 as u64);

            // Update vault (subtract USD value)
            vault.value = math::sub_fixed(vault.value, usd_value);
            vault.total_shares = math::sub_fixed(total_shares_val, shares);
        };

        // Check and update token balance (raw token amount)
        {
            let balance_key = encode_balance_key(market_id_val, token_id);
            let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
            assert!(std::table::contains(&token_balances.balances, balance_key), error::invalid_state(E_INSUFFICIENT_BALANCE));
            let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
            assert!(token_amount <= *balance, error::invalid_state(E_INSUFFICIENT_BALANCE));
            *balance = *balance - token_amount;
        };

        // Update user shares
        *user_share = *user_share - shares;

        // Transfer tokens from vault to user (uses FA if initialized, otherwise mock_fusd)
        token_transfer_internal(admin_addr, account_addr, token_id, token_amount);
    }

    /// Get user shares for a specific market and token
    public fun get_user_token_shares(user_addr: address, market_id_val: u64, token_id: u64): u64 acquires UserShares {
        if (!exists<UserShares>(user_addr)) {
            return 0
        };
        let share_key = encode_balance_key(market_id_val, token_id);
        let user_shares = borrow_global<UserShares>(user_addr);
        if (!std::table::contains(&user_shares.shares, share_key)) {
            return 0
        };
        *std::table::borrow(&user_shares.shares, share_key)
    }

    /// Get vault token balance for a specific market and token
    public fun get_vault_token_balance(admin_addr: address, market_id_val: u64, token_id: u64): u64 acquires MarketTokenBalances {
        if (!exists<MarketTokenBalances>(admin_addr)) {
            return 0
        };
        let balance_key = encode_balance_key(market_id_val, token_id);
        let token_balances = borrow_global<MarketTokenBalances>(admin_addr);
        if (!std::table::contains(&token_balances.balances, balance_key)) {
            return 0
        };
        *std::table::borrow(&token_balances.balances, balance_key)
    }

    /// Get total registered tokens count
    public fun get_token_count(admin_addr: address): u64 acquires TokenRegistry {
        if (!exists<TokenRegistry>(admin_addr)) {
            return 0
        };
        let registry = borrow_global<TokenRegistry>(admin_addr);
        registry.next_token_id
    }

    /// Add value to vault (public helper for trading/liquidation modules)
    /// Note: This function is deprecated - use market-specific vault operations instead
    public fun add_vault_value(admin_addr: address, market_id: MarketId, amount: u64) acquires MarketVaults {
        let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
        let market_id_value = markets::get_market_id_value(&market_id);
        assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
        let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
        vault.value = math::add_fixed(vault.value, amount);
    }

    /// Subtract value from vault (public helper for trading/liquidation modules)
    /// Note: This function is deprecated - use market-specific vault operations instead
    public fun subtract_vault_value(admin_addr: address, market_id: MarketId, amount: u64) acquires MarketVaults {
        let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
        let market_id_value = markets::get_market_id_value(&market_id);
        assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
        let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
        assert!(amount <= vault.value, error::invalid_state(E_VAULT_NOT_INITIALIZED));
        vault.value = math::sub_fixed(vault.value, amount);
    }

    /// Open a position in a specific market
    /// Transfers margin + fee from trader to vault in settlement token
    /// Returns position ID
    public fun open_position(
        account: &signer,
        market_id: MarketId,
        is_long: bool,
        margin: u64,
        leverage: u64,
        admin_addr: address,
    ): u64 acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        use std::error;

        // Check if system is paused
        assert!(!admin::is_paused(admin_addr), error::invalid_state(admin::get_system_paused_error()));

        // Check if market exists and is active
        assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let account_addr = signer::address_of(account);
        let market_id_value = markets::get_market_id_value(&market_id);

        // Get settlement token for this market
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);

        // Get price from oracle for this specific market
        let (entry_price, _) = oracle::get_price(admin_addr, market_id_value);
        assert!(entry_price > 0, error::invalid_argument(5));

        // Check price staleness
        let (_, is_stale) = oracle::get_price_checked(admin_addr, market_id_value);
        assert!(!is_stale, error::invalid_state(oracle::get_stale_price_error()));

        let cfg = markets::get_market_config(admin_addr, market_id);
        // Calculate position parameters
        assert!(leverage <= types::max_leverage(&cfg), error::invalid_argument(1));
        assert!(margin > 0, error::invalid_argument(3));
        assert!(leverage > 0, error::invalid_argument(4));
        let notional = math::notional(margin, leverage);
        //let required_margin = math::mul_fixed(notional, types::init_mr(&cfg));
        //assert!(margin >= required_margin, error::invalid_argument(2));

        // Check open interest limit
        let max_oi = types::max_open_interest(&cfg);
        if (max_oi > 0) {
            let market_oi = borrow_global<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow(&market_oi.oi_data, market_id_value);
            let current_oi = if (is_long) { oi_data.long_oi } else { oi_data.short_oi };
            assert!(current_oi + notional <= max_oi, error::invalid_state(E_EXCEEDS_OPEN_INTEREST));
        };

        let fee = math::mul_fixed(notional, types::fee_rate(&cfg));
        let total_deposit = math::add_fixed(margin, fee);

        // Transfer tokens from trader to vault (uses FA if initialized, otherwise mock_fusd)
        token_deposit(admin_addr, account, settlement_token_id, total_deposit);

        // Update vault value
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            vault.value = math::add_fixed(vault.value, total_deposit);
        };

        // Update settlement token balance in vault
        {
            let balance_key = encode_balance_key(market_id_value, settlement_token_id);
            let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
            if (!std::table::contains(&token_balances.balances, balance_key)) {
                std::table::add(&mut token_balances.balances, balance_key, 0);
            };
            let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
            *balance = *balance + total_deposit;
        };

        // Create and store position (each market has independent position_id counter)
        let pos = types::create_position(is_long, margin, leverage, notional, entry_price, fee, 0);
        let position_id: u64;
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            position_id = store.next_position_id;
            std::table::add(&mut store.positions, position_id, pos);
            store.next_position_id = store.next_position_id + 1;
        };

        // Update open interest
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            if (is_long) {
                oi_data.long_oi = oi_data.long_oi + notional;
            } else {
                oi_data.short_oi = oi_data.short_oi + notional;
            };
        };

        // Track position ownership for trader self-close
        {
            let position_owners = borrow_global_mut<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            std::table::add(&mut position_owners.owners, position_key, account_addr);
        };

        // Emit position opened event
        events::emit_position_opened(
            market_id_value,
            account_addr,
            position_id,
            is_long,
            margin,
            leverage,
            notional,
            entry_price,
            fee,
        );

        position_id
    }

    /// Open a position with slippage protection
    /// acceptable_price: For longs, execution price must be <= acceptable_price
    ///                   For shorts, execution price must be >= acceptable_price
    ///                   Set to 0 to disable slippage check
    public fun open_position_with_slippage(
        account: &signer,
        market_id: MarketId,
        is_long: bool,
        margin: u64,
        leverage: u64,
        admin_addr: address,
        acceptable_price: u64,
    ): u64 acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        use std::error;

        // Check if system is paused
        assert!(!admin::is_paused(admin_addr), error::invalid_state(admin::get_system_paused_error()));

        // Check if market exists and is active
        assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let account_addr = signer::address_of(account);
        let market_id_value = markets::get_market_id_value(&market_id);

        // Get settlement token for this market
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);

        // Get price from oracle for this specific market
        let (entry_price, _) = oracle::get_price(admin_addr, market_id_value);
        assert!(entry_price > 0, error::invalid_argument(5));

        // Check price staleness
        let (_, is_stale) = oracle::get_price_checked(admin_addr, market_id_value);
        assert!(!is_stale, error::invalid_state(oracle::get_stale_price_error()));

        // Slippage check (only if acceptable_price > 0)
        if (acceptable_price > 0) {
            if (is_long) {
                // For longs: entry_price must be <= acceptable_price
                assert!(entry_price <= acceptable_price, error::invalid_state(E_SLIPPAGE_EXCEEDED));
            } else {
                // For shorts: entry_price must be >= acceptable_price
                assert!(entry_price >= acceptable_price, error::invalid_state(E_SLIPPAGE_EXCEEDED));
            };
        };

        let cfg = markets::get_market_config(admin_addr, market_id);
        // Calculate position parameters
        assert!(leverage <= types::max_leverage(&cfg), error::invalid_argument(1));
        assert!(margin > 0, error::invalid_argument(3));
        assert!(leverage > 0, error::invalid_argument(4));
        let notional = math::notional(margin, leverage);
        //let required_margin = math::mul_fixed(notional, types::init_mr(&cfg));
        //assert!(margin >= required_margin, error::invalid_argument(2));

        // Check open interest limit
        let max_oi = types::max_open_interest(&cfg);
        if (max_oi > 0) {
            let market_oi = borrow_global<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow(&market_oi.oi_data, market_id_value);
            let current_oi = if (is_long) { oi_data.long_oi } else { oi_data.short_oi };
            assert!(current_oi + notional <= max_oi, error::invalid_state(E_EXCEEDS_OPEN_INTEREST));
        };

        let fee = math::mul_fixed(notional, types::fee_rate(&cfg));
        let total_deposit = math::add_fixed(margin, fee);

        // Transfer tokens from trader to vault (uses FA if initialized, otherwise mock_fusd)
        token_deposit(admin_addr, account, settlement_token_id, total_deposit);

        // Update vault value
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            vault.value = math::add_fixed(vault.value, total_deposit);
        };

        // Update settlement token balance in vault
        {
            let balance_key = encode_balance_key(market_id_value, settlement_token_id);
            let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
            if (!std::table::contains(&token_balances.balances, balance_key)) {
                std::table::add(&mut token_balances.balances, balance_key, 0);
            };
            let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
            *balance = *balance + total_deposit;
        };

        // Create and store position (each market has independent position_id counter)
        let pos = types::create_position(is_long, margin, leverage, notional, entry_price, fee, 0);
        let position_id: u64;
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            position_id = store.next_position_id;
            std::table::add(&mut store.positions, position_id, pos);
            store.next_position_id = store.next_position_id + 1;
        };

        // Update open interest
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            if (is_long) {
                oi_data.long_oi = oi_data.long_oi + notional;
            } else {
                oi_data.short_oi = oi_data.short_oi + notional;
            };
        };

        // Track position ownership for trader self-close
        {
            let position_owners = borrow_global_mut<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            std::table::add(&mut position_owners.owners, position_key, account_addr);
        };

        // Emit position opened event
        events::emit_position_opened(
            market_id_value,
            account_addr,
            position_id,
            is_long,
            margin,
            leverage,
            notional,
            entry_price,
            fee,
        );

        position_id
    }

    /// Close a position in a specific market
    /// Transfers payout from vault to trader in settlement token
    /// Called by admin/keeper on behalf of trader
    /// Returns amount paid to trader
    public fun close_position(
        admin: &signer,
        trader_addr: address,
        market_id: MarketId,
        position_id: u64,
    ): u64 acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        use std::error;

        let admin_addr = signer::address_of(admin);

        // Check if system is paused
        assert!(!admin::is_paused(admin_addr), error::invalid_state(admin::get_system_paused_error()));

        // Check if market exists and is active
        assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let market_id_value = markets::get_market_id_value(&market_id);

        // Get settlement token for this market
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);

        // Get price from oracle for this specific market
        let (exit_price, _) = oracle::get_price(admin_addr, market_id_value);
        assert!(exit_price > 0, error::invalid_argument(5));

        // Check price staleness
        let (_, is_stale) = oracle::get_price_checked(admin_addr, market_id_value);
        assert!(!is_stale, error::invalid_state(oracle::get_stale_price_error()));

        // Get and remove position from market's position store
        let pos: Position;
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
            pos = std::table::remove(&mut store.positions, position_id);
        };

        // Update open interest (reduce by position notional)
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            let pos_notional = types::notional(&pos);
            if (types::is_long(&pos)) {
                oi_data.long_oi = if (oi_data.long_oi >= pos_notional) { oi_data.long_oi - pos_notional } else { 0 };
            } else {
                oi_data.short_oi = if (oi_data.short_oi >= pos_notional) { oi_data.short_oi - pos_notional } else { 0 };
            };
        };

        // Remove position ownership
        {
            let position_owners = borrow_global_mut<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            if (std::table::contains(&position_owners.owners, position_key)) {
                std::table::remove(&mut position_owners.owners, position_key);
            };
        };

        // Calculate PnL and payout
        let entry_price = types::entry_price(&pos);
        let (pnl_abs, is_profit) = math::pnl(types::is_long(&pos), types::notional(&pos), exit_price, entry_price);
        let pnl_value = if (is_profit) { pnl_abs } else { 0 };
        let amount_to_trader = position::equity(&pos, exit_price);

        // Update vault value
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            vault.value = math::sub_fixed(vault.value, amount_to_trader);
        };

        // Update settlement token balance and transfer to trader
        if (amount_to_trader > 0) {
            // Deduct from vault's settlement token balance
            {
                let balance_key = encode_balance_key(market_id_value, settlement_token_id);
                let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
                assert!(std::table::contains(&token_balances.balances, balance_key), error::invalid_state(E_INSUFFICIENT_BALANCE));
                let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
                assert!(amount_to_trader <= *balance, error::invalid_state(E_INSUFFICIENT_BALANCE));
                *balance = *balance - amount_to_trader;
            };

            // Transfer tokens from vault to trader (uses FA if initialized, otherwise mock_fusd)
            token_withdraw(admin_addr, trader_addr, settlement_token_id, amount_to_trader);
        };

        // Emit position closed event
        events::emit_position_closed(
            market_id_value,
            trader_addr,
            position_id,
            exit_price,
            amount_to_trader,
            pnl_value,
            amount_to_trader > 0,
        );

        amount_to_trader
    }

    /// Close a position with slippage protection
    /// min_exit_price: Minimum acceptable exit price (for longs, to ensure profit)
    ///                 For shorts, this is the maximum price (shorts want lower exit)
    ///                 Set to 0 to disable slippage check
    public fun close_position_with_slippage(
        admin: &signer,
        trader_addr: address,
        market_id: MarketId,
        position_id: u64,
        min_exit_price: u64,
    ): u64 acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        use std::error;

        let admin_addr = signer::address_of(admin);

        // Check if system is paused
        assert!(!admin::is_paused(admin_addr), error::invalid_state(admin::get_system_paused_error()));

        // Check if market exists and is active
        assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let market_id_value = markets::get_market_id_value(&market_id);

        // Get settlement token for this market
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);

        // Get price from oracle for this specific market
        let (exit_price, _) = oracle::get_price(admin_addr, market_id_value);
        assert!(exit_price > 0, error::invalid_argument(5));

        // Check price staleness
        let (_, is_stale) = oracle::get_price_checked(admin_addr, market_id_value);
        assert!(!is_stale, error::invalid_state(oracle::get_stale_price_error()));

        // Get position to check direction for slippage
        let pos: Position;
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
            pos = std::table::remove(&mut store.positions, position_id);
        };

        // Slippage check (only if min_exit_price > 0)
        if (min_exit_price > 0) {
            if (types::is_long(&pos)) {
                // For longs: exit_price must be >= min_exit_price (want higher price)
                assert!(exit_price >= min_exit_price, error::invalid_state(E_SLIPPAGE_EXCEEDED));
            } else {
                // For shorts: exit_price must be <= min_exit_price (want lower price, so min is actually max)
                assert!(exit_price <= min_exit_price, error::invalid_state(E_SLIPPAGE_EXCEEDED));
            };
        };

        // Update open interest (reduce by position notional)
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            let pos_notional = types::notional(&pos);
            if (types::is_long(&pos)) {
                oi_data.long_oi = if (oi_data.long_oi >= pos_notional) { oi_data.long_oi - pos_notional } else { 0 };
            } else {
                oi_data.short_oi = if (oi_data.short_oi >= pos_notional) { oi_data.short_oi - pos_notional } else { 0 };
            };
        };

        // Remove position ownership
        {
            let position_owners = borrow_global_mut<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            if (std::table::contains(&position_owners.owners, position_key)) {
                std::table::remove(&mut position_owners.owners, position_key);
            };
        };

        // Calculate PnL and payout
        let entry_price = types::entry_price(&pos);
        let (pnl_abs, is_profit) = math::pnl(types::is_long(&pos), types::notional(&pos), exit_price, entry_price);
        let pnl_value = if (is_profit) { pnl_abs } else { 0 };
        let amount_to_trader = position::equity(&pos, exit_price);

        // Update vault value
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            vault.value = math::sub_fixed(vault.value, amount_to_trader);
        };

        // Update settlement token balance and transfer to trader
        if (amount_to_trader > 0) {
            // Deduct from vault's settlement token balance
            {
                let balance_key = encode_balance_key(market_id_value, settlement_token_id);
                let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
                assert!(std::table::contains(&token_balances.balances, balance_key), error::invalid_state(E_INSUFFICIENT_BALANCE));
                let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
                assert!(amount_to_trader <= *balance, error::invalid_state(E_INSUFFICIENT_BALANCE));
                *balance = *balance - amount_to_trader;
            };

            // Transfer tokens from vault to trader (uses FA if initialized, otherwise mock_fusd)
            token_withdraw(admin_addr, trader_addr, settlement_token_id, amount_to_trader);
        };

        // Emit position closed event
        events::emit_position_closed(
            market_id_value,
            trader_addr,
            position_id,
            exit_price,
            amount_to_trader,
            pnl_value,
            amount_to_trader > 0,
        );

        amount_to_trader
    }

    /// Get position owner address
    /// Returns 0x0 if position doesn't exist or has no owner
    public fun get_position_owner(admin_addr: address, market_id: MarketId, position_id: u64): address acquires PositionOwners {
        let market_id_value = markets::get_market_id_value(&market_id);
        if (!exists<PositionOwners>(admin_addr)) {
            return @0x0
        };
        let position_owners = borrow_global<PositionOwners>(admin_addr);
        let position_key = encode_position_key(market_id_value, position_id);
        if (!std::table::contains(&position_owners.owners, position_key)) {
            return @0x0
        };
        *std::table::borrow(&position_owners.owners, position_key)
    }

    /// Close a position by the trader (self-close)
    /// Unlike close_position, this is called by the trader who owns the position
    /// Transfers payout from vault to trader using transfer_internal (no admin signer needed)
    /// Returns amount paid to trader
    public fun close_position_by_trader(
        trader: &signer,
        market_id: MarketId,
        position_id: u64,
        admin_addr: address,
    ): u64 acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        use std::error;

        let trader_addr = signer::address_of(trader);

        // Check if system is paused
        assert!(!admin::is_paused(admin_addr), error::invalid_state(admin::get_system_paused_error()));

        // Check if market exists and is active
        assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let market_id_value = markets::get_market_id_value(&market_id);

        // Verify caller is the position owner
        {
            let position_owners = borrow_global<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            assert!(std::table::contains(&position_owners.owners, position_key), error::permission_denied(E_NOT_POSITION_OWNER));
            let owner = *std::table::borrow(&position_owners.owners, position_key);
            assert!(owner == trader_addr, error::permission_denied(E_NOT_POSITION_OWNER));
        };

        // Get settlement token for this market
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);

        // Get price from oracle for this specific market
        let (exit_price, _) = oracle::get_price(admin_addr, market_id_value);
        assert!(exit_price > 0, error::invalid_argument(5));

        // Check price staleness
        let (_, is_stale) = oracle::get_price_checked(admin_addr, market_id_value);
        assert!(!is_stale, error::invalid_state(oracle::get_stale_price_error()));

        // Get and remove position from market's position store
        let pos: Position;
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
            pos = std::table::remove(&mut store.positions, position_id);
        };

        // Update open interest (reduce by position notional)
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            let pos_notional = types::notional(&pos);
            if (types::is_long(&pos)) {
                oi_data.long_oi = if (oi_data.long_oi >= pos_notional) { oi_data.long_oi - pos_notional } else { 0 };
            } else {
                oi_data.short_oi = if (oi_data.short_oi >= pos_notional) { oi_data.short_oi - pos_notional } else { 0 };
            };
        };

        // Remove position ownership
        {
            let position_owners = borrow_global_mut<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            if (std::table::contains(&position_owners.owners, position_key)) {
                std::table::remove(&mut position_owners.owners, position_key);
            };
        };

        // Calculate PnL and payout
        let entry_price = types::entry_price(&pos);
        let (pnl_abs, is_profit) = math::pnl(types::is_long(&pos), types::notional(&pos), exit_price, entry_price);
        let pnl_value = if (is_profit) { pnl_abs } else { 0 };
        let amount_to_trader = position::equity(&pos, exit_price);

        // Update vault value
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            vault.value = math::sub_fixed(vault.value, amount_to_trader);
        };

        // Update settlement token balance and transfer to trader
        if (amount_to_trader > 0) {
            // Deduct from vault's settlement token balance
            {
                let balance_key = encode_balance_key(market_id_value, settlement_token_id);
                let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
                assert!(std::table::contains(&token_balances.balances, balance_key), error::invalid_state(E_INSUFFICIENT_BALANCE));
                let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
                assert!(amount_to_trader <= *balance, error::invalid_state(E_INSUFFICIENT_BALANCE));
                *balance = *balance - amount_to_trader;
            };

            // Transfer tokens from vault to trader (uses FA if initialized, otherwise mock_fusd)
            token_transfer_internal(admin_addr, trader_addr, settlement_token_id, amount_to_trader);
        };

        // Emit position closed event
        events::emit_position_closed(
            market_id_value,
            trader_addr,
            position_id,
            exit_price,
            amount_to_trader,
            pnl_value,
            amount_to_trader > 0,
        );

        amount_to_trader
    }

    /// Close a position by the trader with slippage protection
    /// min_exit_price: For longs, price must be >= this; for shorts, price must be <= this
    /// Set to 0 to disable slippage check
    public fun close_position_by_trader_with_slippage(
        trader: &signer,
        market_id: MarketId,
        position_id: u64,
        admin_addr: address,
        min_exit_price: u64,
    ): u64 acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        use std::error;

        let trader_addr = signer::address_of(trader);

        // Check if system is paused
        assert!(!admin::is_paused(admin_addr), error::invalid_state(admin::get_system_paused_error()));

        // Check if market exists and is active
        assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let market_id_value = markets::get_market_id_value(&market_id);

        // Verify caller is the position owner
        {
            let position_owners = borrow_global<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            assert!(std::table::contains(&position_owners.owners, position_key), error::permission_denied(E_NOT_POSITION_OWNER));
            let owner = *std::table::borrow(&position_owners.owners, position_key);
            assert!(owner == trader_addr, error::permission_denied(E_NOT_POSITION_OWNER));
        };

        // Get settlement token for this market
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);

        // Get price from oracle for this specific market
        let (exit_price, _) = oracle::get_price(admin_addr, market_id_value);
        assert!(exit_price > 0, error::invalid_argument(5));

        // Check price staleness
        let (_, is_stale) = oracle::get_price_checked(admin_addr, market_id_value);
        assert!(!is_stale, error::invalid_state(oracle::get_stale_price_error()));

        // Get and remove position from market's position store
        let pos: Position;
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
            pos = std::table::remove(&mut store.positions, position_id);
        };

        // Slippage check (only if min_exit_price > 0)
        if (min_exit_price > 0) {
            if (types::is_long(&pos)) {
                // For longs: exit_price must be >= min_exit_price (want higher price)
                assert!(exit_price >= min_exit_price, error::invalid_state(E_SLIPPAGE_EXCEEDED));
            } else {
                // For shorts: exit_price must be <= min_exit_price (want lower price, so min is actually max)
                assert!(exit_price <= min_exit_price, error::invalid_state(E_SLIPPAGE_EXCEEDED));
            };
        };

        // Update open interest (reduce by position notional)
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            let pos_notional = types::notional(&pos);
            if (types::is_long(&pos)) {
                oi_data.long_oi = if (oi_data.long_oi >= pos_notional) { oi_data.long_oi - pos_notional } else { 0 };
            } else {
                oi_data.short_oi = if (oi_data.short_oi >= pos_notional) { oi_data.short_oi - pos_notional } else { 0 };
            };
        };

        // Remove position ownership
        {
            let position_owners = borrow_global_mut<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            if (std::table::contains(&position_owners.owners, position_key)) {
                std::table::remove(&mut position_owners.owners, position_key);
            };
        };

        // Calculate PnL and payout
        let entry_price = types::entry_price(&pos);
        let (pnl_abs, is_profit) = math::pnl(types::is_long(&pos), types::notional(&pos), exit_price, entry_price);
        let pnl_value = if (is_profit) { pnl_abs } else { 0 };
        let amount_to_trader = position::equity(&pos, exit_price);

        // Update vault value
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            vault.value = math::sub_fixed(vault.value, amount_to_trader);
        };

        // Update settlement token balance and transfer to trader
        if (amount_to_trader > 0) {
            // Deduct from vault's settlement token balance
            {
                let balance_key = encode_balance_key(market_id_value, settlement_token_id);
                let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
                assert!(std::table::contains(&token_balances.balances, balance_key), error::invalid_state(E_INSUFFICIENT_BALANCE));
                let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
                assert!(amount_to_trader <= *balance, error::invalid_state(E_INSUFFICIENT_BALANCE));
                *balance = *balance - amount_to_trader;
            };

            // Transfer tokens from vault to trader (uses FA if initialized, otherwise mock_fusd)
            token_transfer_internal(admin_addr, trader_addr, settlement_token_id, amount_to_trader);
        };

        // Emit position closed event
        events::emit_position_closed(
            market_id_value,
            trader_addr,
            position_id,
            exit_price,
            amount_to_trader,
            pnl_value,
            amount_to_trader > 0,
        );

        amount_to_trader
    }

    /// Liquidate a position in a specific market
    /// Pays reward to liquidator in settlement token
    /// Returns (reward_to_liquidator, value_to_vault)
    public fun liquidate(
        _liquidator: &signer,
        liquidator_addr: address,
        trader_addr: address,
        market_id: MarketId,
        position_id: u64,
        admin_addr: address,
    ): (u64, u64) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, TokenRegistry {
        use std::error;

        // Check if market exists and is active
        assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let market_id_value = markets::get_market_id_value(&market_id);

        // Get settlement token for this market
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);

        // Get price from oracle for this specific market
        let (liquidation_price, _) = oracle::get_price(admin_addr, market_id_value);
        assert!(liquidation_price > 0, error::invalid_argument(2));

        // Check price staleness
        let (_, is_stale) = oracle::get_price_checked(admin_addr, market_id_value);
        assert!(!is_stale, error::invalid_state(oracle::get_stale_price_error()));

        // Get and remove position from market's position store
        let pos: Position;
        {
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
            pos = std::table::remove(&mut store.positions, position_id);
        };

        // Update open interest (reduce by position notional)
        {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            let pos_notional = types::notional(&pos);
            if (types::is_long(&pos)) {
                oi_data.long_oi = if (oi_data.long_oi >= pos_notional) { oi_data.long_oi - pos_notional } else { 0 };
            } else {
                oi_data.short_oi = if (oi_data.short_oi >= pos_notional) { oi_data.short_oi - pos_notional } else { 0 };
            };
        };

        // Liquidation logic
        let cfg = markets::get_market_config(admin_addr, market_id);
        assert!(position::should_liquidate(&pos, liquidation_price, &cfg), error::invalid_state(1));
        let equity_val = position::equity(&pos, liquidation_price);
        if (equity_val == 0) {
            // Emit event even for zero equity liquidation
            events::emit_position_liquidated(
                market_id_value,
                trader_addr,
                liquidator_addr,
                position_id,
                liquidation_price,
                0,
                0,
            );
            return (0, 0)
        };
        
        // Calculate payouts:
        // - reward: liquidator reward (typically 5% of equity)
        // - to_trader: remaining equity after reward goes back to trader
        let reward = math::mul_fixed(equity_val, types::liq_reward_rate(&cfg));
        let to_trader = math::sub_fixed(equity_val, reward);
        let total_payout = equity_val; // reward + to_trader

        // Update vault value - subtract the total amount being paid out (equity_val)
        // The original margin was added to vault during open_position
        // Now we're paying out the remaining equity (which is margin +/- PnL)
        {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            // Subtract total payout from vault
            vault.value = math::sub_fixed(vault.value, total_payout);
        };

        // Deduct total payout from vault's settlement token balance
        {
            let balance_key = encode_balance_key(market_id_value, settlement_token_id);
            let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
            assert!(std::table::contains(&token_balances.balances, balance_key), error::invalid_state(E_INSUFFICIENT_BALANCE));
            let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
            assert!(total_payout <= *balance, error::invalid_state(E_INSUFFICIENT_BALANCE));
            *balance = *balance - total_payout;
        };

        // Pay reward to liquidator (uses FA if initialized, otherwise mock_fusd)
        if (reward > 0) {
            token_transfer_internal(admin_addr, liquidator_addr, settlement_token_id, reward);
        };

        // Pay remaining equity to trader (the liquidated user gets back their remaining equity minus reward)
        if (to_trader > 0) {
            token_transfer_internal(admin_addr, trader_addr, settlement_token_id, to_trader);
        };

        // Emit liquidation event
        events::emit_position_liquidated(
            market_id_value,
            trader_addr,
            liquidator_addr,
            position_id,
            liquidation_price,
            reward,
            to_trader, // Now correctly named as "to_trader" instead of misleading "to_vault"
        );

        (reward, to_trader)
    }

    /// Get position equity for a specific market
    public fun get_position_equity(
        account_addr: address,
        market_id: MarketId,
        position_id: u64,
        p_now: u64,
    ): u64 acquires MarketPositionStores {
        let market_id_value = markets::get_market_id_value(&market_id);
        let market_stores = borrow_global<MarketPositionStores>(account_addr);
        let store = std::table::borrow(&market_stores.stores, market_id_value);
        assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
        let pos = std::table::borrow(&store.positions, position_id);
        position::equity(pos, p_now)
    }

    /// Get position margin ratio for a specific market
    public fun get_margin_ratio(
        account_addr: address,
        market_id: MarketId,
        position_id: u64,
        p_now: u64,
    ): u64 acquires MarketPositionStores {
        let market_id_value = markets::get_market_id_value(&market_id);
        let market_stores = borrow_global<MarketPositionStores>(account_addr);
        let store = std::table::borrow(&market_stores.stores, market_id_value);
        assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
        let pos = std::table::borrow(&store.positions, position_id);
        position::margin_ratio(pos, p_now)
    }

    /// Check if position should be liquidated for a specific market
    public fun should_liquidate(
        account_addr: address,
        market_id: MarketId,
        position_id: u64,
        p_now: u64,
    ): bool acquires MarketPositionStores {
        let market_id_value = markets::get_market_id_value(&market_id);
        let market_stores = borrow_global<MarketPositionStores>(account_addr);
        let store = std::table::borrow(&market_stores.stores, market_id_value);
        assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
        let pos = std::table::borrow(&store.positions, position_id);
        let cfg = markets::get_market_config(account_addr, market_id);
        position::should_liquidate(pos, p_now, &cfg)
    }

    /// Get vault value for a specific market
    public fun get_vault_value(account_addr: address, market_id: MarketId    ): u64 acquires MarketVaults {
        let vault = get_vault(account_addr, market_id);
        vault.value
    }

    /// Get vault total shares for a specific market
    public fun get_vault_total_shares(account_addr: address, market_id: MarketId): u64 acquires MarketVaults {
        let vault = get_vault(account_addr, market_id);
        vault.total_shares
    }

    /// Get open interest for a specific market
    /// Returns (long_oi, short_oi)
    public fun get_open_interest(admin_addr: address, market_id: MarketId): (u64, u64) acquires MarketOpenInterest {
        let market_id_value = markets::get_market_id_value(&market_id);
        if (!exists<MarketOpenInterest>(admin_addr)) {
            return (0, 0)
        };
        let market_oi = borrow_global<MarketOpenInterest>(admin_addr);
        if (!std::table::contains(&market_oi.oi_data, market_id_value)) {
            return (0, 0)
        };
        let oi_data = std::table::borrow(&market_oi.oi_data, market_id_value);
        (oi_data.long_oi, oi_data.short_oi)
    }

    /// Pay funding for a position in a specific market
    /// This should be called periodically (e.g., every 8 hours)
    public fun pay_funding(
        account: &signer,
        market_id: MarketId,
        position_id: u64,
        oracle_addr: address,
        long_notional: u64,
        short_notional: u64,
    ) acquires MarketPositionStores {
        use std::error;

        // Check if market exists and is active
        assert!(markets::market_exists(oracle_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
        assert!(markets::is_market_active(oracle_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));

        let account_addr = signer::address_of(account);
        let market_id_value = markets::get_market_id_value(&market_id);
        let market_stores = borrow_global_mut<MarketPositionStores>(account_addr);
        let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);

        assert!(std::table::contains(&store.positions, position_id), error::not_found(E_VAULT_NOT_INITIALIZED));
        let pos = std::table::borrow_mut(&mut store.positions, position_id);
        
        // Calculate funding rate
        let funding_rate = funding::calculate_funding_rate(long_notional, short_notional);
        
        // Get time elapsed (simplified: use funding period, in production should track last funding time)
        let time_elapsed = funding::get_funding_period(); // Use full period for simplicity
        
        // Apply funding
        let _new_funding_paid = funding::apply_funding(pos, funding_rate, time_elapsed);
        
        // Calculate funding amount paid
        let (funding_amount, _) = funding::calculate_funding_payment(pos, funding_rate, time_elapsed);
        
        // Get is_long value before ending borrow
        let is_long_val = types::is_long(pos);

        // Emit funding paid event
        events::emit_funding_paid(
            market_id_value,
            account_addr,
            position_id,
            funding_rate,
            funding_amount,
            is_long_val,
        );
    }

    /// Update price in oracle for a specific market (authorized updaters only)
    public fun update_price(updater: &signer, oracle_addr: address, market_id: MarketId, price: u64) {
        let market_id_value = markets::get_market_id_value(&market_id);
        oracle::update_price(updater, oracle_addr, market_id_value, price);
    }

    /// Admin functions - Pause system
    public fun pause_system(admin: &signer) {
        admin::pause(admin);
    }

    /// Admin functions - Unpause system
    public fun unpause_system(admin: &signer) {
        admin::unpause(admin);
    }

    /// Admin functions - Update max leverage
    public fun update_max_leverage(admin: &signer, new_leverage: u64) {
        admin::update_max_leverage(admin, new_leverage);
    }

    /// Admin functions - Update initial margin ratio
    public fun update_init_mr(admin: &signer, new_mr: u64) {
        admin::update_init_mr(admin, new_mr);
    }

    /// Admin functions - Update maintenance margin ratio
    public fun update_maint_mr(admin: &signer, new_mr: u64) {
        admin::update_maint_mr(admin, new_mr);
    }

    /// Admin functions - Update fee rate
    public fun update_fee_rate(admin: &signer, new_rate: u64) {
        admin::update_fee_rate(admin, new_rate);
    }

    /// Admin functions - Update liquidation reward rate
    public fun update_liq_reward_rate(admin: &signer, new_rate: u64) {
        admin::update_liq_reward_rate(admin, new_rate);
    }

    /// Admin functions - Add price updater
    public fun add_price_updater(admin: &signer, oracle_addr: address, updater: address) {
        oracle::add_price_updater(admin, oracle_addr, updater);
    }

    /// Admin functions - Remove price updater
    public fun remove_price_updater(admin: &signer, oracle_addr: address, updater: address) {
        oracle::remove_price_updater(admin, oracle_addr, updater);
    }

    /// Get current price from oracle for a specific market
    public fun get_current_price(oracle_addr: address, market_id: MarketId): (u64, u64) {
        let market_id_value = markets::get_market_id_value(&market_id);
        oracle::get_price(oracle_addr, market_id_value)
    }

    /// Check if price is stale for a specific market
    public fun is_price_stale(oracle_addr: address, market_id: MarketId): bool {
        let market_id_value = markets::get_market_id_value(&market_id);
        oracle::is_price_stale(oracle_addr, market_id_value)
    }

    /// Check arbitrage opportunity between two markets
    public fun check_arbitrage(
        market1_id: MarketId,
        market2_id: MarketId,
        oracle1_addr: address,
        oracle2_addr: address,
    ): (u64, bool) {
        arbitrage::check_arbitrage_opportunity(market1_id, market2_id, oracle1_addr, oracle2_addr)
    }

    /// Calculate arbitrage profit potential
    public fun calculate_arbitrage_profit(
        market1_id: MarketId,
        market2_id: MarketId,
        oracle1_addr: address,
        oracle2_addr: address,
        amount: u64,
    ): u64 {
        arbitrage::calculate_arbitrage_profit(market1_id, market2_id, oracle1_addr, oracle2_addr, amount)
    }

    /// Detect arbitrage opportunity
    public fun detect_arbitrage(
        market1_id: MarketId,
        market2_id: MarketId,
        oracle1_addr: address,
        oracle2_addr: address,
        amount: u64,
    ): arbitrage::ArbitrageOpportunity {
        arbitrage::detect_arbitrage(market1_id, market2_id, oracle1_addr, oracle2_addr, amount)
    }

    /// Get market info
    public fun get_market_info(admin_addr: address, market_id: MarketId): markets::MarketInfo {
        markets::get_market_info(admin_addr, market_id)
    }

    /// Check if market exists
    public fun market_exists(admin_addr: address, market_id: MarketId): bool {
        markets::market_exists(admin_addr, market_id)
    }

    /// Check if market is active
    public fun is_market_active(admin_addr: address, market_id: MarketId): bool {
        markets::is_market_active(admin_addr, market_id)
    }

    /// Get market config for a specific market
    public fun get_market_config(admin_addr: address, market_id: MarketId): types::MarketConfig {
        markets::get_market_config(admin_addr, market_id)
    }

    /// Update market config (admin only)
    public fun update_market_config(
        admin: &signer,
        market_id: MarketId,
        new_config: types::MarketConfig,
    ) {
        markets::update_market_config(admin, market_id, new_config);
    }

    /// Activate/deactivate market (admin only)
    public fun set_market_active(
        admin: &signer,
        market_id: MarketId,
        is_active: bool,
    ) {
        markets::set_market_active(admin, market_id, is_active);
    }

    // ============================================
    // Entry functions for CLI calls
    // These accept u64 market_id instead of MarketId struct
    // ============================================

    /// Initialize the system (entry point)
    public entry fun initialize_entry(admin: &signer) {
        initialize(admin);
    }

    /// Register a new market (entry point)
    /// Returns nothing (entry functions can't return values)
    public entry fun register_market_entry(
        admin: &signer,
        symbol: vector<u8>,
        base_asset: vector<u8>,
        quote_asset: vector<u8>,
        max_leverage: u64,
        init_mr: u64,
        maint_mr: u64,
        fee_rate: u64,
        liq_reward_rate: u64,
        initial_price: u64,
        settlement_token_id: u64,
    ) acquires MarketVaults, MarketPositionStores, MarketOpenInterest {
        let config = types::create_market_config(max_leverage, init_mr, maint_mr, fee_rate, liq_reward_rate);
        register_market(admin, symbol, base_asset, quote_asset, config, initial_price, settlement_token_id);
    }

    /// Deposit into vault (entry point)
    public entry fun deposit_entry(
        account: &signer,
        market_id_val: u64,
        amount: u64,
    ) acquires MarketVaults, MarketTokenBalances, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        deposit(account, market_id, amount);
    }

    /// Withdraw from vault (entry point)
    public entry fun withdraw_entry(
        account: &signer,
        market_id_val: u64,
        shares: u64,
    ) acquires MarketVaults {
        let market_id = markets::create_market_id(market_id_val);
        withdraw(account, market_id, shares);
    }

    /// Open position (entry point)
    /// Trader calls this to open a position, transferring margin to admin's vault
    public entry fun open_position_entry(
        account: &signer,
        market_id_val: u64,
        is_long: bool,
        margin: u64,
        leverage: u64,
        admin_addr: address,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        open_position(account, market_id, is_long, margin, leverage, admin_addr);
    }

    /// Close position (entry point)
    /// Admin calls this to close a trader's position and pay out
    public entry fun close_position_entry(
        admin: &signer,
        trader_addr: address,
        market_id_val: u64,
        position_id: u64,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        close_position(admin, trader_addr, market_id, position_id);
    }

    /// Open position with slippage protection (entry point)
    /// acceptable_price: For longs, price must be <= this; for shorts, price must be >= this
    public entry fun open_position_with_slippage_entry(
        account: &signer,
        market_id_val: u64,
        is_long: bool,
        margin: u64,
        leverage: u64,
        admin_addr: address,
        acceptable_price: u64,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        open_position_with_slippage(account, market_id, is_long, margin, leverage, admin_addr, acceptable_price);
    }

    /// Close position with slippage protection (entry point)
    /// min_exit_price: For longs, price must be >= this; for shorts, price must be <= this
    public entry fun close_position_with_slippage_entry(
        admin: &signer,
        trader_addr: address,
        market_id_val: u64,
        position_id: u64,
        min_exit_price: u64,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        close_position_with_slippage(admin, trader_addr, market_id, position_id, min_exit_price);
    }

    /// Close position by trader (entry point)
    /// Trader calls this to close their own position
    public entry fun close_position_by_trader_entry(
        trader: &signer,
        market_id_val: u64,
        position_id: u64,
        admin_addr: address,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        close_position_by_trader(trader, market_id, position_id, admin_addr);
    }

    /// Close position by trader with slippage protection (entry point)
    /// min_exit_price: For longs, price must be >= this; for shorts, price must be <= this
    public entry fun close_position_by_trader_with_slippage_entry(
        trader: &signer,
        market_id_val: u64,
        position_id: u64,
        admin_addr: address,
        min_exit_price: u64,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        close_position_by_trader_with_slippage(trader, market_id, position_id, admin_addr, min_exit_price);
    }

    /// Liquidate position (entry point)
    /// Admin calls this to liquidate a position and pay reward to liquidator
    public entry fun liquidate_entry(
        liquidator: &signer,
        liquidator_addr: address,
        trader_addr: address,
        market_id_val: u64,
        position_id: u64,
        admin_addr: address,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        liquidate(liquidator, liquidator_addr, trader_addr, market_id, position_id, admin_addr);
    }

    /// Update price (entry point)
    public entry fun update_price_entry(
        updater: &signer,
        oracle_addr: address,
        market_id_val: u64,
        price: u64,
    ) {
        let market_id = markets::create_market_id(market_id_val);
        update_price(updater, oracle_addr, market_id, price);
    }

    /// Pause system (entry point)
    public entry fun pause_system_entry(admin: &signer) {
        pause_system(admin);
    }

    /// Unpause system (entry point)
    public entry fun unpause_system_entry(admin: &signer) {
        unpause_system(admin);
    }

    // ============================================
    // View functions for debugging
    // ============================================

    #[view]
    /// Check if TokenRegistry exists and has token_id
    public fun view_token_exists(admin_addr: address, token_id: u64): bool acquires TokenRegistry {
        if (!exists<TokenRegistry>(admin_addr)) {
            return false
        };
        let registry = borrow_global<TokenRegistry>(admin_addr);
        std::table::contains(&registry.tokens, token_id)
    }

    #[view]
    /// Get vault data for a market
    public fun view_vault_data(admin_addr: address, market_id_val: u64): (u64, u64) acquires MarketVaults {
        if (!exists<MarketVaults>(admin_addr)) {
            return (0, 0)
        };
        let market_vaults = borrow_global<MarketVaults>(admin_addr);
        if (!std::table::contains(&market_vaults.vaults, market_id_val)) {
            return (0, 0)
        };
        let vault = std::table::borrow(&market_vaults.vaults, market_id_val);
        (vault.value, vault.total_shares)
    }

    #[view]
    /// Check FA vault status
    public fun view_fa_vault_initialized(admin_addr: address): bool {
        fa_vault::is_initialized(admin_addr)
    }

    #[view]
    /// Get token metadata address
    public fun view_token_metadata(admin_addr: address, token_id: u64): address acquires TokenRegistry {
        let token_info = get_token_info(admin_addr, token_id);
        token_info.metadata_addr
    }

    #[view]
    /// Get user balance for a token
    public fun view_user_balance(admin_addr: address, user_addr: address, token_id: u64): u64 acquires TokenRegistry {
        let token_info = get_token_info(admin_addr, token_id);
        fa_vault::balance_of(user_addr, fa_vault::get_metadata(token_info.metadata_addr))
    }

    #[view]
    /// Get settlement token id for a market
    public fun view_settlement_token(admin_addr: address, market_id_val: u64): u64 {
        let market_id = markets::create_market_id(market_id_val);
        markets::get_settlement_token_id(admin_addr, market_id)
    }

    /// Test token deposit only (for debugging)
    public entry fun test_token_deposit(
        account: &signer,
        admin_addr: address,
        token_id: u64,
        amount: u64,
    ) acquires TokenRegistry {
        token_deposit(admin_addr, account, token_id, amount);
    }

    /// Test open_position step by step (for debugging)
    public entry fun test_open_position_steps(
        account: &signer,
        market_id_val: u64,
        is_long: bool,
        margin: u64,
        leverage: u64,
        admin_addr: address,
        step: u64,
    ) acquires MarketVaults, MarketTokenBalances, MarketPositionStores, MarketOpenInterest, PositionOwners, TokenRegistry {
        use std::error;
        let account_addr = signer::address_of(account);
        let market_id = markets::create_market_id(market_id_val);
        let market_id_value = markets::get_market_id_value(&market_id);
        let settlement_token_id = markets::get_settlement_token_id(admin_addr, market_id);
        let (entry_price, _) = oracle::get_price(admin_addr, market_id_value);

        if (step >= 1) {
            assert!(!admin::is_paused(admin_addr), error::invalid_state(admin::get_system_paused_error()));
            assert!(markets::market_exists(admin_addr, market_id), error::not_found(E_MARKET_NOT_FOUND));
            assert!(markets::is_market_active(admin_addr, market_id), error::invalid_state(E_MARKET_INACTIVE));
            assert!(entry_price > 0, error::invalid_argument(5));
            let cfg = markets::get_market_config(admin_addr, market_id);
            assert!(leverage <= types::max_leverage(&cfg), error::invalid_argument(1));
            assert!(margin > 0, error::invalid_argument(3));
            assert!(leverage > 0, error::invalid_argument(4));
        };
        if (step == 1) return;

        let cfg = markets::get_market_config(admin_addr, market_id);
        let notional = math::notional(margin, leverage);
        let fee = math::mul_fixed(notional, types::fee_rate(&cfg));
        let total_deposit = math::add_fixed(margin, fee);

        if (step >= 2) { token_deposit(admin_addr, account, settlement_token_id, total_deposit); };
        if (step == 2) return;

        if (step >= 3) {
            let market_vaults = borrow_global_mut<MarketVaults>(admin_addr);
            assert!(std::table::contains(&market_vaults.vaults, market_id_value), error::not_found(E_MARKET_NOT_FOUND));
            let vault = std::table::borrow_mut(&mut market_vaults.vaults, market_id_value);
            vault.value = math::add_fixed(vault.value, total_deposit);
        };
        if (step == 3) return;

        if (step >= 4) {
            let balance_key = encode_balance_key(market_id_value, settlement_token_id);
            let token_balances = borrow_global_mut<MarketTokenBalances>(admin_addr);
            if (!std::table::contains(&token_balances.balances, balance_key)) {
                std::table::add(&mut token_balances.balances, balance_key, 0);
            };
            let balance = std::table::borrow_mut(&mut token_balances.balances, balance_key);
            *balance = *balance + total_deposit;
        };
        if (step == 4) return;

        let position_id: u64 = 0;
        if (step >= 5) {
            let pos = types::create_position(is_long, margin, leverage, notional, entry_price, fee, 0);
            let market_stores = borrow_global_mut<MarketPositionStores>(admin_addr);
            let store = std::table::borrow_mut(&mut market_stores.stores, market_id_value);
            position_id = store.next_position_id;
            std::table::add(&mut store.positions, position_id, pos);
            store.next_position_id = store.next_position_id + 1;
        };
        if (step == 5) return;

        if (step >= 6) {
            let market_oi = borrow_global_mut<MarketOpenInterest>(admin_addr);
            let oi_data = std::table::borrow_mut(&mut market_oi.oi_data, market_id_value);
            if (is_long) { oi_data.long_oi = oi_data.long_oi + notional; }
            else { oi_data.short_oi = oi_data.short_oi + notional; };
        };
        if (step == 6) return;

        if (step >= 7) {
            let position_owners = borrow_global_mut<PositionOwners>(admin_addr);
            let position_key = encode_position_key(market_id_value, position_id);
            std::table::add(&mut position_owners.owners, position_key, account_addr);
        };
    }

    /// Full copy of open_position for debugging
    public entry fun debug_open_position(
        account: &signer,
        market_id_val: u64,
        is_long: bool,
        margin: u64,
        leverage: u64,
        admin_addr: address,
    ) acquires MarketVaults, MarketPositionStores, MarketTokenBalances, MarketOpenInterest, PositionOwners, TokenRegistry {
        let market_id = markets::create_market_id(market_id_val);
        let _ = open_position(account, market_id, is_long, margin, leverage, admin_addr);
    }
}
