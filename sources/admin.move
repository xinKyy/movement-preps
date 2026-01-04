module perps::admin {
    use std::signer;
    use std::error;
    use perps::types::{Self, MarketConfig};

    /// Error codes
    const E_NOT_AUTHORIZED: u64 = 1;
    const E_INVALID_VALUE: u64 = 2;
    const E_SYSTEM_PAUSED: u64 = 3;
    
    /// Get system paused error code
    public fun get_system_paused_error(): u64 {
        E_SYSTEM_PAUSED
    }

    /// Admin configuration storage
    public struct AdminConfig has key {
        admin: address,
        is_paused: bool,
        market_config: MarketConfig,
    }

    /// Initialize admin config
    public entry fun initialize(admin: &signer) {
        let admin_addr = signer::address_of(admin);
        assert!(!exists<AdminConfig>(admin_addr), error::already_exists(E_NOT_AUTHORIZED));
        
        move_to(admin, AdminConfig {
            admin: admin_addr,
            is_paused: false,
            market_config: types::create_default_config(),
        });
    }

    /// Check if caller is admin
    public fun is_admin(admin_addr: address, caller: address): bool acquires AdminConfig {
        if (!exists<AdminConfig>(admin_addr)) {
            return false
        };
        let config = borrow_global<AdminConfig>(admin_addr);
        config.admin == caller
    }

    /// Check if system is paused
    public fun is_paused(admin_addr: address): bool acquires AdminConfig {
        if (!exists<AdminConfig>(admin_addr)) {
            return false
        };
        let config = borrow_global<AdminConfig>(admin_addr);
        config.is_paused
    }

    /// Pause system (admin only)
    public entry fun pause(admin: &signer) acquires AdminConfig {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<AdminConfig>(admin_addr);
        assert!(config.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        config.is_paused = true;
    }

    /// Unpause system (admin only)
    public entry fun unpause(admin: &signer) acquires AdminConfig {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<AdminConfig>(admin_addr);
        assert!(config.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        config.is_paused = false;
    }

    /// Update max leverage (admin only)
    public entry fun update_max_leverage(admin: &signer, new_leverage: u64) acquires AdminConfig {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<AdminConfig>(admin_addr);
        assert!(config.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        assert!(new_leverage > 0, error::invalid_argument(E_INVALID_VALUE));
        types::set_max_leverage(&mut config.market_config, new_leverage);
    }

    /// Update initial margin ratio (admin only)
    public entry fun update_init_mr(admin: &signer, new_mr: u64) acquires AdminConfig {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<AdminConfig>(admin_addr);
        assert!(config.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        assert!(new_mr > 0, error::invalid_argument(E_INVALID_VALUE));
        types::set_init_mr(&mut config.market_config, new_mr);
    }

    /// Update maintenance margin ratio (admin only)
    public entry fun update_maint_mr(admin: &signer, new_mr: u64) acquires AdminConfig {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<AdminConfig>(admin_addr);
        assert!(config.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        assert!(new_mr > 0, error::invalid_argument(E_INVALID_VALUE));
        types::set_maint_mr(&mut config.market_config, new_mr);
    }

    /// Update fee rate (admin only)
    public entry fun update_fee_rate(admin: &signer, new_rate: u64) acquires AdminConfig {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<AdminConfig>(admin_addr);
        assert!(config.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        types::set_fee_rate(&mut config.market_config, new_rate);
    }

    /// Update liquidation reward rate (admin only)
    public entry fun update_liq_reward_rate(admin: &signer, new_rate: u64) acquires AdminConfig {
        let admin_addr = signer::address_of(admin);
        let config = borrow_global_mut<AdminConfig>(admin_addr);
        assert!(config.admin == admin_addr, error::permission_denied(E_NOT_AUTHORIZED));
        types::set_liq_reward_rate(&mut config.market_config, new_rate);
    }

    /// Get market config
    public fun get_market_config(admin_addr: address): MarketConfig acquires AdminConfig {
        let config = borrow_global<AdminConfig>(admin_addr);
        config.market_config
    }
}
