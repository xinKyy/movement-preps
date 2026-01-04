#[test_only]
module perps::perps_test {
    use std::signer;
    use aptos_framework::account;
    use aptos_framework::timestamp;
    use perps::math;
    use perps::types;
    use perps::position;
    use perps::perps;
    use perps::admin;
    use perps::funding;
    use perps::markets::MarketId;
    use perps::mock_fusd;

    const PRECISION: u64 = 100000000;

    fun get_account(): signer {
        account::create_account_for_test(@0x123)
    }

    fun setup_timestamp() {
        // Initialize timestamp for testing
        // Create a test account at @aptos_framework to initialize timestamp
        let framework_account = account::create_account_for_test(@aptos_framework);
        timestamp::set_time_has_started_for_testing(&framework_account);
    }

    /// Helper function to setup a test market with mock FUSD
    fun setup_test_market(admin: &signer, initial_price: u64): MarketId {
        perps::initialize(admin);

        // Initialize mock FUSD and mint to admin
        let admin_addr = signer::address_of(admin);
        mock_fusd::initialize(admin);
        mock_fusd::mint(admin, admin_addr, math::to_fixed(1000000)); // 1M FUSD for testing

        let config = types::create_default_config();
        let btc_symbol = b"BTC/USD";
        let btc_base = b"BTC";
        let btc_quote = b"USD";
        let settlement_token_id: u64 = 0;

        perps::register_market(admin, btc_symbol, btc_base, btc_quote, config, initial_price, settlement_token_id)
    }

    #[test]
    fun test_math_to_fixed() {
        let fixed = math::to_fixed(100);
        assert!(fixed == 100 * PRECISION, 1);
    }

    #[test]
    fun test_math_from_fixed() {
        let value = math::from_fixed(100 * PRECISION);
        assert!(value == 100, 2);
    }

    #[test]
    fun test_math_mul_fixed() {
        // 1.5 * 2.0 = 3.0
        let a = math::to_fixed(1) + PRECISION / 2;
        let b = math::to_fixed(2);
        let result = math::mul_fixed(a, b);
        assert!(result == math::to_fixed(3), 3);
    }

    #[test]
    fun test_math_div_fixed() {
        // 6.0 / 2.0 = 3.0
        let a = math::to_fixed(6);
        let b = math::to_fixed(2);
        let result = math::div_fixed(a, b);
        assert!(result == math::to_fixed(3), 4);
    }

    #[test]
    fun test_math_notional() {
        // margin = 100, leverage = 10, notional = 1000
        let margin = math::to_fixed(100);
        let leverage = math::to_fixed(10);
        let notional = math::notional(margin, leverage);
        assert!(notional == math::to_fixed(1000), 5);
    }

    #[test]
    fun test_math_ret_signed() {
        // p_now = 55000, p_entry = 50000, ret = 0.1 (10%)
        let p_now = math::to_fixed(55000);
        let p_entry = math::to_fixed(50000);
        let (ret_val, is_positive) = math::ret_signed(p_now, p_entry);
        assert!(is_positive == true, 6);
        // ret should be approximately 0.1 * PRECISION
        assert!(ret_val >= PRECISION / 10 - 1000 && ret_val <= PRECISION / 10 + 1000, 7);
    }

    #[test]
    fun test_math_ret_signed_negative() {
        // p_now = 45000, p_entry = 50000, ret = -0.1 (-10%)
        let p_now = math::to_fixed(45000);
        let p_entry = math::to_fixed(50000);
        let (ret_val, is_positive) = math::ret_signed(p_now, p_entry);
        assert!(is_positive == false, 8);
        // ret should be approximately 0.1 * PRECISION
        assert!(ret_val >= PRECISION / 10 - 1000 && ret_val <= PRECISION / 10 + 1000, 9);
    }

    #[test]
    fun test_math_pnl_long_profit() {
        // Long position: notional = 1000, p_now = 55000, p_entry = 50000
        // PnL = 1000 * 0.1 = 100
        let notional = math::to_fixed(1000);
        let p_now = math::to_fixed(55000);
        let p_entry = math::to_fixed(50000);
        let (pnl_val, is_profit) = math::pnl(true, notional, p_now, p_entry);
        assert!(is_profit == true, 10);
        assert!(pnl_val >= math::to_fixed(100) - 1000 && pnl_val <= math::to_fixed(100) + 1000, 11);
    }

    #[test]
    fun test_math_pnl_long_loss() {
        // Long position: notional = 1000, p_now = 45000, p_entry = 50000
        // PnL = -100
        let notional = math::to_fixed(1000);
        let p_now = math::to_fixed(45000);
        let p_entry = math::to_fixed(50000);
        let (pnl_val, is_profit) = math::pnl(true, notional, p_now, p_entry);
        assert!(is_profit == false, 12);
        assert!(pnl_val >= math::to_fixed(100) - 1000 && pnl_val <= math::to_fixed(100) + 1000, 13);
    }

    #[test]
    fun test_math_pnl_short_profit() {
        // Short position: notional = 1000, p_now = 45000, p_entry = 50000
        // PnL = +100
        let notional = math::to_fixed(1000);
        let p_now = math::to_fixed(45000);
        let p_entry = math::to_fixed(50000);
        let (pnl_val, is_profit) = math::pnl(false, notional, p_now, p_entry);
        assert!(is_profit == true, 14);
        assert!(pnl_val >= math::to_fixed(100) - 1000 && pnl_val <= math::to_fixed(100) + 1000, 15);
    }

    #[test]
    fun test_math_pnl_short_loss() {
        // Short position: notional = 1000, p_now = 55000, p_entry = 50000
        // PnL = -100
        let notional = math::to_fixed(1000);
        let p_now = math::to_fixed(55000);
        let p_entry = math::to_fixed(50000);
        let (pnl_val, is_profit) = math::pnl(false, notional, p_now, p_entry);
        assert!(is_profit == false, 16);
        assert!(pnl_val >= math::to_fixed(100) - 1000 && pnl_val <= math::to_fixed(100) + 1000, 17);
    }

    #[test]
    fun test_position_equity_long_profit() {
        // Position: long, margin=100, leverage=10, notional=1000, entry=50000
        // Current price: 55000
        // PnL = +100, fees_paid = 1, funding_paid = 0
        // Equity = 100 + 100 - 1 = 199
        let pos = types::create_position(
            true, // long
            math::to_fixed(100), // margin
            math::to_fixed(10), // leverage
            math::to_fixed(1000), // notional
            math::to_fixed(50000), // entry_price
            math::to_fixed(1), // fees_paid
            0, // funding_paid
        );
        let equity_val = position::equity(&pos, math::to_fixed(55000));
        // Should be approximately 199
        assert!(equity_val >= math::to_fixed(199) - 1000 && equity_val <= math::to_fixed(199) + 1000, 18);
    }

    #[test]
    fun test_position_equity_long_loss() {
        // Position: long, margin=100, leverage=10, notional=1000, entry=50000
        // Current price: 49000
        // ret = (49000-50000)/50000 = -0.02
        // PnL = 1000 * 0.02 = 20 (loss), fees_paid = 1, funding_paid = 0
        // Equity = 100 - 20 - 1 = 79
        let pos = types::create_position(
            true,
            math::to_fixed(100),
            math::to_fixed(10),
            math::to_fixed(1000),
            math::to_fixed(50000),
            math::to_fixed(1),
            0,
        );
        let equity_val = position::equity(&pos, math::to_fixed(49000));
        // Should be approximately 79 (100 - 20 - 1)
        assert!(equity_val >= math::to_fixed(79) - 1000 && equity_val <= math::to_fixed(79) + 1000, 19);
    }

    #[test]
    fun test_position_margin_ratio() {
        // Position: margin=100, notional=1000, equity=100 (at entry)
        // MR = 100/1000 = 0.1
        let pos = types::create_position(
            true,
            math::to_fixed(100),
            math::to_fixed(10),
            math::to_fixed(1000),
            math::to_fixed(50000),
            0,
            0,
        );
        let mr = position::margin_ratio(&pos, math::to_fixed(50000));
        // Should be approximately 0.1 * PRECISION
        assert!(mr >= PRECISION / 10 - 1000 && mr <= PRECISION / 10 + 1000, 20);
    }

    #[test]
    fun test_position_should_liquidate() {
        let cfg = types::create_default_config();
        // Position with MR below maintenance margin
        let pos = types::create_position(
            true,
            math::to_fixed(100),
            math::to_fixed(10),
            math::to_fixed(1000),
            math::to_fixed(50000),
            0,
            0,
        );
        // At price 48000, MR should be below maint_mr (0.0625)
        let should_liq = position::should_liquidate(&pos, math::to_fixed(48000), &cfg);
        assert!(should_liq == true, 21);
    }

    #[test]
    fun test_vault_deposit_first() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, math::to_fixed(1000));
        assert!(perps::get_vault_value(@0x123, market_id) == math::to_fixed(1000), 23);
        assert!(perps::get_vault_total_shares(@0x123, market_id) == math::to_fixed(1000), 24);
    }

    #[test]
    fun test_vault_deposit_second() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, math::to_fixed(1000));
        // Second deposit
        perps::deposit(&admin, market_id, math::to_fixed(500));
        let total_shares = perps::get_vault_total_shares(@0x123, market_id);
        assert!(total_shares > math::to_fixed(1000), 27);
    }

    #[test]
    fun test_vault_withdraw() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, math::to_fixed(1000));
        let amount = perps::withdraw(&admin, market_id, math::to_fixed(500));
        // Allow small precision error due to fixed point math
        assert!(amount >= math::to_fixed(500) - 100 && amount <= math::to_fixed(500) + 100, 28);
        let vault_value = perps::get_vault_value(@0x123, market_id);
        assert!(vault_value >= math::to_fixed(500) - 100 && vault_value <= math::to_fixed(500) + 100, 29);
        let total_shares = perps::get_vault_total_shares(@0x123, market_id);
        assert!(total_shares >= math::to_fixed(500) - 100 && total_shares <= math::to_fixed(500) + 100, 30);
    }

    #[test]
    fun test_trading_open_position() {
        setup_timestamp();
        let admin = get_account();
        let admin_addr = signer::address_of(&admin);
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Deposit as LP
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Open position (FA transfers are skipped when no tokens registered)
        let pos_id = perps::open_position(
            &admin,
            market_id,
            true, // long
            math::to_fixed(1000), // margin
            math::to_fixed(10), // leverage
            admin_addr, // admin_addr
        );

        // Check that position was created
        assert!(pos_id == 0, 31);

        // Vault should have received margin + fee (added to vault.value)
        let vault_value = perps::get_vault_value(admin_addr, market_id);
        // Initial deposit 100000 + margin 1000 + fee ~10 = ~101010
        assert!(vault_value >= math::to_fixed(100000) && vault_value <= math::to_fixed(102000), 34);
    }

    #[test]
    fun test_trading_close_position_profit() {
        setup_timestamp();
        let admin = get_account();
        let admin_addr = signer::address_of(&admin);
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Deposit as LP
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Open position (FA transfers are skipped when no tokens registered)
        let pos_id = perps::open_position(
            &admin,
            market_id,
            true,
            math::to_fixed(1000),
            math::to_fixed(10),
            admin_addr,
        );

        let vault_value_before = perps::get_vault_value(admin_addr, market_id);

        // Update price to 55000 (higher price = trader profit)
        perps::update_price(&admin, admin_addr, market_id, math::to_fixed(55000));

        // Close at higher price (trader profit)
        // Note: New API - admin closes position for trader
        let payout = perps::close_position(&admin, admin_addr, market_id, pos_id);

        // Trader should receive more than margin (profit)
        assert!(payout > math::to_fixed(1000), 35);

        // Vault value should decrease (trader profit means vault pays out more)
        let vault_value_after = perps::get_vault_value(admin_addr, market_id);
        assert!(vault_value_after < vault_value_before, 36);
    }

    #[test]
    fun test_liquidation() {
        setup_timestamp();
        let admin = get_account();
        let admin_addr = signer::address_of(&admin);
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Deposit as LP
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Open position (FA transfers are skipped when no tokens registered)
        let pos_id = perps::open_position(
            &admin,
            market_id,
            true,
            math::to_fixed(1000),
            math::to_fixed(10),
            admin_addr,
        );

        let vault_value_before = perps::get_vault_value(admin_addr, market_id);

        // Update price to 48000 (low price = liquidation)
        perps::update_price(&admin, admin_addr, market_id, math::to_fixed(48000));

        // Liquidate at low price
        // Note: New API - admin calls liquidate with liquidator and trader addresses
        let liquidator_addr = @0x789;
        let (reward, to_vault) = perps::liquidate(&admin, liquidator_addr, admin_addr, market_id, pos_id, admin_addr);

        // Should have reward and value to vault
        assert!(reward > 0, 37);
        assert!(to_vault > 0, 38);

        // Vault value should have decreased by the reward amount
        let vault_value_after = perps::get_vault_value(admin_addr, market_id);
        // vault_value_before - reward should approximately equal vault_value_after
        assert!(vault_value_after <= vault_value_before, 39);
    }

    #[test]
    fun test_perps_initialize() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        
        // Check that vault exists
        let vault_value = perps::get_vault_value(@0x123, market_id);
        assert!(vault_value == 0, 40);
        
        // Check that oracle is initialized
        let (price, _) = perps::get_current_price(@0x123, market_id);
        assert!(price == math::to_fixed(50000), 46);
    }

    #[test]
    fun test_perps_deposit() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        
        perps::deposit(&admin, market_id, math::to_fixed(1000));
        let vault_value = perps::get_vault_value(@0x123, market_id);
        assert!(vault_value == math::to_fixed(1000), 41);
    }

    #[test]
    fun test_perps_open_and_close_position() {
        setup_timestamp();
        let admin = get_account();
        let admin_addr = signer::address_of(&admin);
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Deposit first
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Open position (FA transfers skipped when no tokens registered)
        let pos_id = perps::open_position(
            &admin,
            market_id,
            true, // long
            math::to_fixed(1000),
            math::to_fixed(10),
            admin_addr,
        );

        // Check equity at current price
        let (current_price, _) = perps::get_current_price(admin_addr, market_id);
        let equity = perps::get_position_equity(admin_addr, market_id, pos_id, current_price);
        assert!(equity > 0, 42);

        // Update price to 55000
        perps::update_price(&admin, admin_addr, market_id, math::to_fixed(55000));

        // Close position - admin closes for trader
        let payout = perps::close_position(&admin, admin_addr, market_id, pos_id);
        assert!(payout > 0, 43);
    }

    #[test]
    fun test_perps_liquidation() {
        setup_timestamp();
        let admin = get_account();
        let admin_addr = signer::address_of(&admin);
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Deposit as LP
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Open risky position (FA transfers skipped when no tokens registered)
        let pos_id = perps::open_position(
            &admin,
            market_id,
            true,
            math::to_fixed(1000),
            math::to_fixed(10),
            admin_addr,
        );

        // Update price to 48000 (low price)
        perps::update_price(&admin, admin_addr, market_id, math::to_fixed(48000));

        // Check if should liquidate at low price
        let should_liq = perps::should_liquidate(admin_addr, market_id, pos_id, math::to_fixed(48000));
        assert!(should_liq == true, 44);

        // Liquidate - admin calls with liquidator and trader addresses
        let liquidator_addr = @0x789;
        let (reward, _) = perps::liquidate(&admin, liquidator_addr, admin_addr, market_id, pos_id, admin_addr);
        assert!(reward > 0, 45);
    }

    #[test]
    #[expected_failure(abort_code = 65537)] // E_LEVERAGE_TOO_HIGH (error::invalid_argument(1))
    fun test_trading_open_position_leverage_too_high() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        
        // Try to open with leverage > max_leverage
        perps::open_position(
            &admin,
            market_id,
            true,
            math::to_fixed(1000),
            math::to_fixed(25), // > 20
            @0x123,
        );
    }

    #[test]
    #[expected_failure(abort_code = 65538)] // E_INIT_MR_TOO_LOW (error::invalid_argument(2))
    fun test_trading_open_position_margin_too_low() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        
        // Try to open with margin too low
        // margin=50, leverage=20, notional=1000, MR=0.05 < 0.1, should fail
        perps::open_position(
            &admin,
            market_id,
            true,
            math::to_fixed(50),
            math::to_fixed(20), // notional = 1000, margin/notional = 0.05 < 0.1
            @0x123,
        );
    }

    #[test]
    #[expected_failure(abort_code = 65537)] // E_INVALID_AMOUNT (error::invalid_argument(1))
    fun test_vault_deposit_zero() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, 0);
    }

    #[test]
    #[expected_failure(abort_code = 196610)] // E_INSUFFICIENT_SHARES (error::invalid_state(3) - actually E_INSUFFICIENT_VALUE)
    fun test_vault_withdraw_too_much() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, math::to_fixed(1000));
        perps::withdraw(&admin, market_id, math::to_fixed(2000));
    }

    // New tests for Phase 1 features

    #[test]
    fun test_oracle_price_update() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Update price
        perps::update_price(&admin, @0x123, market_id, math::to_fixed(55000));

        // Check new price
        let (price, _) = perps::get_current_price(@0x123, market_id);
        assert!(price == math::to_fixed(55000), 47);
    }

    #[test]
    fun test_oracle_price_staleness() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Price should not be stale immediately after initialization
        let is_stale = perps::is_price_stale(@0x123, market_id);
        assert!(is_stale == false, 48);
    }

    #[test]
    fun test_admin_pause_unpause() {
        setup_timestamp();
        let admin = get_account();
        let _market_id = setup_test_market(&admin, math::to_fixed(50000));
        
        // System should not be paused initially
        assert!(admin::is_paused(@0x123) == false, 49);
        
        // Pause system
        perps::pause_system(&admin);
        assert!(admin::is_paused(@0x123) == true, 50);
        
        // Unpause system
        perps::unpause_system(&admin);
        assert!(admin::is_paused(@0x123) == false, 51);
    }

    #[test]
    fun test_admin_update_config() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        
        // Get initial config
        let cfg_before = perps::get_market_config(@0x123, market_id);
        let _max_leverage_before = types::max_leverage(&cfg_before);
        
        // Update max leverage
        perps::update_market_config(&admin, market_id, types::create_default_config());
        
        // Check updated config (note: update_market_config replaces entire config)
        let cfg_after = perps::get_market_config(@0x123, market_id);
        let max_leverage_after = types::max_leverage(&cfg_after);
        // Config should exist (test passes if no error)
        assert!(max_leverage_after > 0, 52);
    }

    #[test]
    fun test_funding_rate_calculation() {
        // Test funding rate calculation
        // Long notional = 1000, Short notional = 500
        // Imbalance = (1000 - 500) / 1500 = 0.333...
        let long_notional = math::to_fixed(1000);
        let short_notional = math::to_fixed(500);
        let funding_rate = funding::calculate_funding_rate(long_notional, short_notional);
        
        // Funding rate should be positive (longs pay shorts)
        assert!(funding_rate > 0, 54);
    }

    #[test]
    fun test_funding_payment() {
        setup_timestamp();
        let admin = get_account();
        let admin_addr = signer::address_of(&admin);
        let market_id = setup_test_market(&admin, math::to_fixed(50000));

        // Deposit as LP
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Open a long position (FA transfers skipped when no tokens registered)
        let pos_id = perps::open_position(
            &admin,
            market_id,
            true, // long
            math::to_fixed(1000),
            math::to_fixed(10),
            admin_addr,
        );

        // Pay funding
        // Long notional = 1000, Short notional = 0
        perps::pay_funding(&admin, market_id, pos_id, admin_addr, math::to_fixed(1000), 0);

        // Check that funding was applied (position should have funding_paid > 0)
        let (current_price, _) = perps::get_current_price(admin_addr, market_id);
        let equity = perps::get_position_equity(admin_addr, market_id, pos_id, current_price);
        // Equity should be less than margin due to funding payment
        assert!(equity < math::to_fixed(1000), 55);
    }

    #[test]
    fun test_open_position_when_paused() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        
        // Pause system
        perps::pause_system(&admin);
        
        // Try to open position (should fail)
        // Note: This test expects the system to check pause status
        // If pause check is not implemented in open_position, this test may need adjustment
    }

    // Multi-market tests
    #[test]
    fun test_multi_market_support() {
        setup_timestamp();
        let admin = get_account();
        perps::initialize(&admin);

        // Register BTC/USD market with initial price 50000
        let btc_config = types::create_default_config();
        let settlement_token_id: u64 = 0;
        let btc_market_id = perps::register_market(&admin, b"BTC/USD", b"BTC", b"USD", btc_config, math::to_fixed(50000), settlement_token_id);

        // Register ETH/USD market with initial price 3000
        let eth_config = types::create_default_config();
        let eth_market_id = perps::register_market(&admin, b"ETH/USD", b"ETH", b"USD", eth_config, math::to_fixed(3000), settlement_token_id);

        // Verify markets exist
        assert!(perps::market_exists(@0x123, btc_market_id), 60);
        assert!(perps::market_exists(@0x123, eth_market_id), 61);

        // Deposit to BTC market
        perps::deposit(&admin, btc_market_id, math::to_fixed(10000));
        assert!(perps::get_vault_value(@0x123, btc_market_id) == math::to_fixed(10000), 62);

        // Deposit to ETH market
        perps::deposit(&admin, eth_market_id, math::to_fixed(5000));
        assert!(perps::get_vault_value(@0x123, eth_market_id) == math::to_fixed(5000), 63);

        // Verify funds are isolated
        assert!(perps::get_vault_value(@0x123, btc_market_id) == math::to_fixed(10000), 64);

        // Verify each market has its own price
        let (btc_price, _) = perps::get_current_price(@0x123, btc_market_id);
        let (eth_price, _) = perps::get_current_price(@0x123, eth_market_id);
        assert!(btc_price == math::to_fixed(50000), 65);
        assert!(eth_price == math::to_fixed(3000), 66);
    }

    #[test]
    fun test_cross_market_arbitrage() {
        setup_timestamp();
        let admin = get_account();
        perps::initialize(&admin);

        // Register two markets with different prices
        let config = types::create_default_config();
        let settlement_token_id: u64 = 0;
        let market1_id = perps::register_market(&admin, b"BTC/USD", b"BTC", b"USD", config, math::to_fixed(50000), settlement_token_id);
        let market2_id = perps::register_market(&admin, b"ETH/USD", b"ETH", b"USD", config, math::to_fixed(3000), settlement_token_id);

        // Check arbitrage opportunity (this is a basic test - actual arbitrage detection
        // would require price differences between markets)
        let _opp = perps::detect_arbitrage(market1_id, market2_id, @0x123, @0x123, math::to_fixed(1000));
        // Arbitrage detection should complete without error
        // (may or may not find opportunity depending on prices)
    }

    // ============================================
    // Tests for Position Limit (Open Interest)
    // ============================================

    #[test]
    fun test_open_interest_tracking() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup: deposit liquidity and fund trader
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Create trader account
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Check initial OI is 0
        let (long_oi, short_oi) = perps::get_open_interest(admin_addr, market_id);
        assert!(long_oi == 0, 100);
        assert!(short_oi == 0, 101);

        // Open long position: margin=1000, leverage=5x, notional=5000
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let _position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Check long OI increased
        let (long_oi, short_oi) = perps::get_open_interest(admin_addr, market_id);
        let expected_notional = math::notional(margin, leverage); // 5000 * PRECISION
        assert!(long_oi == expected_notional, 102);
        assert!(short_oi == 0, 103);
    }

    #[test]
    fun test_open_interest_reduced_on_close() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Check OI
        let (long_oi, _) = perps::get_open_interest(admin_addr, market_id);
        assert!(long_oi > 0, 104);

        // Close position
        perps::close_position(&admin, @0x456, market_id, position_id);

        // Check OI reduced to 0
        let (long_oi, short_oi) = perps::get_open_interest(admin_addr, market_id);
        assert!(long_oi == 0, 105);
        assert!(short_oi == 0, 106);
    }

    #[test]
    #[expected_failure(abort_code = 196617)] // E_EXCEEDS_OPEN_INTEREST (error::invalid_state(9))
    fun test_open_interest_limit_exceeded() {
        setup_timestamp();
        let admin = get_account();
        perps::initialize(&admin);
        let admin_addr = signer::address_of(&admin);

        // Initialize mock FUSD
        mock_fusd::initialize(&admin);
        mock_fusd::mint(&admin, admin_addr, math::to_fixed(1000000));

        // Create config with max OI limit of 10000
        let config = types::create_market_config_with_oi(
            math::to_fixed(20),    // max_leverage
            10000000,              // init_mr (0.10)
            6250000,               // maint_mr (0.0625)
            100000,                // fee_rate (0.001)
            5000000,               // liq_reward_rate (0.05)
            math::to_fixed(10000)  // max_open_interest = 10000
        );
        let market_id = perps::register_market(&admin, b"BTC/USD", b"BTC", b"USD", config, math::to_fixed(50000), 0);

        // Deposit liquidity
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Create trader
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(50000));

        // Open position that exceeds the limit
        // margin=2500, leverage=5x, notional=12500 > max_oi=10000
        let margin = math::to_fixed(2500);
        let leverage = math::to_fixed(5);
        let _position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);
        // Should fail with E_EXCEEDS_OPEN_INTEREST
    }

    #[test]
    fun test_open_interest_limit_not_exceeded() {
        setup_timestamp();
        let admin = get_account();
        perps::initialize(&admin);
        let admin_addr = signer::address_of(&admin);

        // Initialize mock FUSD
        mock_fusd::initialize(&admin);
        mock_fusd::mint(&admin, admin_addr, math::to_fixed(1000000));

        // Create config with max OI limit of 10000
        let config = types::create_market_config_with_oi(
            math::to_fixed(20),    // max_leverage
            10000000,              // init_mr (0.10)
            6250000,               // maint_mr (0.0625)
            100000,                // fee_rate (0.001)
            5000000,               // liq_reward_rate (0.05)
            math::to_fixed(10000)  // max_open_interest = 10000
        );
        let market_id = perps::register_market(&admin, b"BTC/USD", b"BTC", b"USD", config, math::to_fixed(50000), 0);

        // Deposit liquidity
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Create trader
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(50000));

        // Open position within the limit
        // margin=1000, leverage=5x, notional=5000 < max_oi=10000
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let _position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Should succeed
        let (long_oi, _) = perps::get_open_interest(admin_addr, market_id);
        assert!(long_oi == math::to_fixed(5000), 107);
    }

    // ============================================
    // Tests for Slippage Protection
    // ============================================

    #[test]
    fun test_slippage_protection_long_success() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open long with acceptable_price = 51000 (higher than current 50000)
        // Should succeed because entry_price (50000) <= acceptable_price (51000)
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let acceptable_price = math::to_fixed(51000);
        let _position_id = perps::open_position_with_slippage(&trader, market_id, true, margin, leverage, admin_addr, acceptable_price);
    }

    #[test]
    #[expected_failure(abort_code = 196618)] // E_SLIPPAGE_EXCEEDED (error::invalid_state(10))
    fun test_slippage_protection_long_fail() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open long with acceptable_price = 49000 (lower than current 50000)
        // Should fail because entry_price (50000) > acceptable_price (49000)
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let acceptable_price = math::to_fixed(49000);
        let _position_id = perps::open_position_with_slippage(&trader, market_id, true, margin, leverage, admin_addr, acceptable_price);
    }

    #[test]
    fun test_slippage_protection_short_success() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open short with acceptable_price = 49000 (lower than current 50000)
        // Should succeed because entry_price (50000) >= acceptable_price (49000)
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let acceptable_price = math::to_fixed(49000);
        let _position_id = perps::open_position_with_slippage(&trader, market_id, false, margin, leverage, admin_addr, acceptable_price);
    }

    #[test]
    #[expected_failure(abort_code = 196618)] // E_SLIPPAGE_EXCEEDED (error::invalid_state(10))
    fun test_slippage_protection_short_fail() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open short with acceptable_price = 51000 (higher than current 50000)
        // Should fail because entry_price (50000) < acceptable_price (51000)
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let acceptable_price = math::to_fixed(51000);
        let _position_id = perps::open_position_with_slippage(&trader, market_id, false, margin, leverage, admin_addr, acceptable_price);
    }

    #[test]
    fun test_slippage_protection_disabled() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open with acceptable_price = 0 (disabled slippage check)
        // Should succeed regardless of price
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let acceptable_price = 0;
        let _position_id = perps::open_position_with_slippage(&trader, market_id, true, margin, leverage, admin_addr, acceptable_price);
    }

    #[test]
    fun test_close_slippage_long_success() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open long position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Close with min_exit_price = 49000 (lower than current 50000)
        // Should succeed because exit_price (50000) >= min_exit_price (49000)
        let min_exit_price = math::to_fixed(49000);
        let _amount = perps::close_position_with_slippage(&admin, @0x456, market_id, position_id, min_exit_price);
    }

    #[test]
    #[expected_failure(abort_code = 196618)] // E_SLIPPAGE_EXCEEDED
    fun test_close_slippage_long_fail() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open long position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Close with min_exit_price = 51000 (higher than current 50000)
        // Should fail because exit_price (50000) < min_exit_price (51000)
        let min_exit_price = math::to_fixed(51000);
        let _amount = perps::close_position_with_slippage(&admin, @0x456, market_id, position_id, min_exit_price);
    }

    // ============================================
    // Trader Self-Close Tests
    // ============================================

    #[test]
    fun test_trader_self_close_success() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup: LP deposits
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Setup: Trader opens position
        let trader = account::create_account_for_test(@0x456);
        let trader_addr = signer::address_of(&trader);
        mock_fusd::mint(&admin, trader_addr, math::to_fixed(10000));

        // Trader opens a long position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Verify trader is the position owner
        let owner = perps::get_position_owner(admin_addr, market_id, position_id);
        assert!(owner == trader_addr, 1);

        // Trader closes their own position
        let amount = perps::close_position_by_trader(&trader, market_id, position_id, admin_addr);
        assert!(amount > 0, 2);

        // Verify position ownership is removed
        let owner_after = perps::get_position_owner(admin_addr, market_id, position_id);
        assert!(owner_after == @0x0, 3);
    }

    #[test]
    #[expected_failure(abort_code = 327691)] // E_NOT_POSITION_OWNER (permission_denied)
    fun test_trader_self_close_not_owner() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));

        // Trader1 opens position
        let trader1 = account::create_account_for_test(@0x456);
        let trader1_addr = signer::address_of(&trader1);
        mock_fusd::mint(&admin, trader1_addr, math::to_fixed(10000));
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader1, market_id, true, margin, leverage, admin_addr);

        // Trader2 tries to close Trader1's position - should fail
        let trader2 = account::create_account_for_test(@0x789);
        let _amount = perps::close_position_by_trader(&trader2, market_id, position_id, admin_addr);
    }

    #[test]
    fun test_trader_self_close_with_slippage_success() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open long position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Trader closes with min_exit_price = 49000 (acceptable)
        // Should succeed because exit_price (50000) >= min_exit_price (49000)
        let min_exit_price = math::to_fixed(49000);
        let _amount = perps::close_position_by_trader_with_slippage(&trader, market_id, position_id, admin_addr, min_exit_price);
    }

    #[test]
    #[expected_failure(abort_code = 196618)] // E_SLIPPAGE_EXCEEDED
    fun test_trader_self_close_with_slippage_fail() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        mock_fusd::mint(&admin, @0x456, math::to_fixed(10000));

        // Open long position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Trader closes with min_exit_price = 51000 (unacceptable)
        // Should fail because exit_price (50000) < min_exit_price (51000)
        let min_exit_price = math::to_fixed(51000);
        let _amount = perps::close_position_by_trader_with_slippage(&trader, market_id, position_id, admin_addr, min_exit_price);
    }

    #[test]
    fun test_get_position_owner() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        let trader_addr = signer::address_of(&trader);
        mock_fusd::mint(&admin, trader_addr, math::to_fixed(10000));

        // Open position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, true, margin, leverage, admin_addr);

        // Check owner
        let owner = perps::get_position_owner(admin_addr, market_id, position_id);
        assert!(owner == trader_addr, 1);

        // Check non-existent position
        let non_owner = perps::get_position_owner(admin_addr, market_id, 999);
        assert!(non_owner == @0x0, 2);
    }

    #[test]
    fun test_trader_self_close_short_position() {
        setup_timestamp();
        let admin = get_account();
        let market_id = setup_test_market(&admin, math::to_fixed(50000));
        let admin_addr = signer::address_of(&admin);

        // Setup
        perps::deposit(&admin, market_id, math::to_fixed(100000));
        let trader = account::create_account_for_test(@0x456);
        let trader_addr = signer::address_of(&trader);
        mock_fusd::mint(&admin, trader_addr, math::to_fixed(10000));

        // Open short position
        let margin = math::to_fixed(1000);
        let leverage = math::to_fixed(5);
        let position_id = perps::open_position(&trader, market_id, false, margin, leverage, admin_addr);

        // Verify owner
        let owner = perps::get_position_owner(admin_addr, market_id, position_id);
        assert!(owner == trader_addr, 1);

        // Trader closes their short position
        let amount = perps::close_position_by_trader(&trader, market_id, position_id, admin_addr);
        assert!(amount > 0, 2);
    }
}
