/// Real Fungible Asset Vault Integration
/// Uses the Aptos Fungible Asset framework for token operations
///
/// Architecture:
/// - Each admin/protocol has a VaultState
/// - VaultState stores a SignerCapability for automated withdrawals
/// - This allows trader self-close without admin signature
module perps::fa_vault {
    use std::signer;
    use std::error;
    use aptos_framework::account::{Self, SignerCapability};
    use aptos_framework::fungible_asset::Metadata;
    use aptos_framework::primary_fungible_store;
    use aptos_framework::object::{Self, Object};

    /// Error codes
    const E_NOT_INITIALIZED: u64 = 1;
    const E_ALREADY_INITIALIZED: u64 = 2;
    const E_INSUFFICIENT_BALANCE: u64 = 3;
    const E_INVALID_TOKEN: u64 = 4;
    const E_NOT_ADMIN: u64 = 5;

    /// Vault state - stores SignerCapability for automated withdrawals
    /// The vault address is derived from the admin address using a seed
    public struct VaultState has key {
        admin: address,
        vault_addr: address,
        vault_signer_cap: SignerCapability,
    }

    /// Seed for creating vault resource account
    const VAULT_SEED: vector<u8> = b"perps_fa_vault";

    /// Initialize vault state for an admin
    /// Creates a resource account as the vault with stored SignerCapability
    public entry fun initialize(admin: &signer) {
        let admin_addr = signer::address_of(admin);
        assert!(!exists<VaultState>(admin_addr), error::already_exists(E_ALREADY_INITIALIZED));

        // Create a resource account for the vault
        let (vault_signer, vault_signer_cap) = account::create_resource_account(admin, VAULT_SEED);
        let vault_addr = signer::address_of(&vault_signer);

        move_to(admin, VaultState {
            admin: admin_addr,
            vault_addr,
            vault_signer_cap,
        });
    }

    /// Check if vault is initialized
    public fun is_initialized(admin_addr: address): bool {
        exists<VaultState>(admin_addr)
    }

    /// Get vault address for an admin
    public fun get_vault_address(admin_addr: address): address acquires VaultState {
        assert!(exists<VaultState>(admin_addr), error::not_found(E_NOT_INITIALIZED));
        let state = borrow_global<VaultState>(admin_addr);
        state.vault_addr
    }

    /// Deposit FA tokens from user to vault
    /// User must have sufficient balance in their primary fungible store
    public fun vault_deposit(
        admin_addr: address,
        from: &signer,
        metadata: Object<Metadata>,
        amount: u64,
    ) acquires VaultState {
        assert!(exists<VaultState>(admin_addr), error::not_found(E_NOT_INITIALIZED));
        let state = borrow_global<VaultState>(admin_addr);

        // Transfer from user's primary store to vault's primary store
        primary_fungible_store::transfer(from, metadata, state.vault_addr, amount);
    }

    /// Withdraw FA tokens from vault to user
    /// Uses stored SignerCapability - no admin signature needed
    public fun vault_withdraw(
        admin_addr: address,
        to: address,
        metadata: Object<Metadata>,
        amount: u64,
    ) acquires VaultState {
        assert!(exists<VaultState>(admin_addr), error::not_found(E_NOT_INITIALIZED));
        let state = borrow_global<VaultState>(admin_addr);

        // Create signer from capability
        let vault_signer = account::create_signer_with_capability(&state.vault_signer_cap);

        // Transfer from vault's primary store to user's primary store
        primary_fungible_store::transfer(&vault_signer, metadata, to, amount);
    }

    /// Internal transfer from vault to user (same as vault_withdraw)
    /// Provided for API compatibility with mock_fusd
    public fun transfer_internal(
        admin_addr: address,
        _from: address,  // Ignored - always transfers from vault
        to: address,
        metadata: Object<Metadata>,
        amount: u64,
    ) acquires VaultState {
        vault_withdraw(admin_addr, to, metadata, amount);
    }

    /// Get balance of an address for a specific token
    public fun balance_of(account: address, metadata: Object<Metadata>): u64 {
        if (!primary_fungible_store::primary_store_exists(account, metadata)) {
            return 0
        };
        primary_fungible_store::balance(account, metadata)
    }

    /// Get vault balance for a specific token
    public fun vault_balance(admin_addr: address, metadata: Object<Metadata>): u64 acquires VaultState {
        let vault_addr = get_vault_address(admin_addr);
        balance_of(vault_addr, metadata)
    }

    /// Check if user has a primary store for the token
    public fun has_store(account: address, metadata: Object<Metadata>): bool {
        primary_fungible_store::primary_store_exists(account, metadata)
    }

    /// Ensure user has a primary store for the token (creates if needed)
    public fun ensure_store(account: &signer, metadata: Object<Metadata>) {
        let account_addr = signer::address_of(account);
        if (!primary_fungible_store::primary_store_exists(account_addr, metadata)) {
            primary_fungible_store::ensure_primary_store_exists(account_addr, metadata);
        };
    }

    /// Get metadata object from address
    public fun get_metadata(metadata_addr: address): Object<Metadata> {
        object::address_to_object<Metadata>(metadata_addr)
    }

    // ============================================
    // Compatibility layer with mock_fusd interface
    // These functions provide the same interface for easier migration
    // ============================================

    /// Deposit (compatible with mock_fusd::vault_deposit signature)
    /// Note: metadata_addr is passed instead of being implicit
    public fun deposit_fa(
        admin_addr: address,
        from: &signer,
        metadata_addr: address,
        amount: u64,
    ) acquires VaultState {
        let metadata = get_metadata(metadata_addr);
        vault_deposit(admin_addr, from, metadata, amount);
    }

    /// Withdraw (compatible with mock_fusd::vault_withdraw signature)
    /// Note: metadata_addr is passed instead of being implicit
    public fun withdraw_fa(
        admin_addr: address,
        to: address,
        metadata_addr: address,
        amount: u64,
    ) acquires VaultState {
        let metadata = get_metadata(metadata_addr);
        vault_withdraw(admin_addr, to, metadata, amount);
    }

    /// Transfer internal (compatible with mock_fusd::transfer_internal)
    public fun transfer_fa(
        admin_addr: address,
        from: address,
        to: address,
        metadata_addr: address,
        amount: u64,
    ) acquires VaultState {
        let metadata = get_metadata(metadata_addr);
        transfer_internal(admin_addr, from, to, metadata, amount);
    }
}
