/// Mock USDT - A real Fungible Asset token for testing
/// This creates an actual FA token that can be used with FA vault
module perps::mock_usdt {
    use std::signer;
    use std::string;
    use std::option;
    use aptos_framework::fungible_asset::{Self, Metadata, MintRef, TransferRef, BurnRef};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::object::{Self, Object};

    /// Error codes
    const E_NOT_INITIALIZED: u64 = 1;
    const E_ALREADY_INITIALIZED: u64 = 2;
    const E_NOT_ADMIN: u64 = 3;

    /// Token refs for minting/burning/transferring
    public struct TokenRefs has key {
        mint_ref: MintRef,
        transfer_ref: TransferRef,
        burn_ref: BurnRef,
        metadata: Object<Metadata>,
    }

    /// Seed for creating the token metadata object
    const TOKEN_SEED: vector<u8> = b"MOCK_USDT";

    /// Initialize and create the Mock USDT FA token
    /// Returns the metadata address for use in FA vault registration
    public entry fun initialize(admin: &signer) {
        let admin_addr = signer::address_of(admin);
        assert!(!exists<TokenRefs>(admin_addr), E_ALREADY_INITIALIZED);

        // Create metadata object with deterministic address
        let constructor_ref = &object::create_named_object(admin, TOKEN_SEED);

        // Create the fungible asset with primary store enabled
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            constructor_ref,
            option::none(), // unlimited max_supply
            string::utf8(b"Mock USDT"),
            string::utf8(b"USDT"),
            6, // 6 decimals like real USDT
            string::utf8(b""), // icon_uri
            string::utf8(b""), // project_uri
        );

        // Generate refs for mint/transfer/burn
        let mint_ref = fungible_asset::generate_mint_ref(constructor_ref);
        let transfer_ref = fungible_asset::generate_transfer_ref(constructor_ref);
        let burn_ref = fungible_asset::generate_burn_ref(constructor_ref);
        let metadata = object::object_from_constructor_ref<Metadata>(constructor_ref);

        // Store refs
        move_to(admin, TokenRefs {
            mint_ref,
            transfer_ref,
            burn_ref,
            metadata,
        });
    }

    /// Get the metadata object address (needed for FA vault registration)
    public fun get_metadata_address(admin_addr: address): address acquires TokenRefs {
        assert!(exists<TokenRefs>(admin_addr), E_NOT_INITIALIZED);
        let refs = borrow_global<TokenRefs>(admin_addr);
        object::object_address(&refs.metadata)
    }

    /// Get the metadata object
    public fun get_metadata(admin_addr: address): Object<Metadata> acquires TokenRefs {
        assert!(exists<TokenRefs>(admin_addr), E_NOT_INITIALIZED);
        let refs = borrow_global<TokenRefs>(admin_addr);
        refs.metadata
    }

    /// Check if Mock USDT is initialized
    public fun is_initialized(admin_addr: address): bool {
        exists<TokenRefs>(admin_addr)
    }

    /// Mint tokens to an address (admin only)
    public entry fun mint(admin: &signer, to: address, amount: u64) acquires TokenRefs {
        let admin_addr = signer::address_of(admin);
        assert!(exists<TokenRefs>(admin_addr), E_NOT_INITIALIZED);

        let refs = borrow_global<TokenRefs>(admin_addr);
        let fa = fungible_asset::mint(&refs.mint_ref, amount);
        primary_fungible_store::deposit(to, fa);
    }

    /// Burn tokens from an address (admin only)
    public entry fun burn(admin: &signer, _from: address, amount: u64) acquires TokenRefs {
        let admin_addr = signer::address_of(admin);
        assert!(exists<TokenRefs>(admin_addr), E_NOT_INITIALIZED);

        let refs = borrow_global<TokenRefs>(admin_addr);
        let fa = primary_fungible_store::withdraw(admin, refs.metadata, amount);
        fungible_asset::burn(&refs.burn_ref, fa);
    }

    /// Get balance of an address
    public fun balance_of(admin_addr: address, account: address): u64 acquires TokenRefs {
        if (!exists<TokenRefs>(admin_addr)) {
            return 0
        };
        let refs = borrow_global<TokenRefs>(admin_addr);
        if (!primary_fungible_store::primary_store_exists(account, refs.metadata)) {
            return 0
        };
        primary_fungible_store::balance(account, refs.metadata)
    }

    /// Transfer tokens between accounts
    public entry fun transfer(from: &signer, to: address, amount: u64, admin_addr: address) acquires TokenRefs {
        assert!(exists<TokenRefs>(admin_addr), E_NOT_INITIALIZED);
        let refs = borrow_global<TokenRefs>(admin_addr);
        primary_fungible_store::transfer(from, refs.metadata, to, amount);
    }

    #[view]
    /// View function to get metadata address
    public fun view_metadata_address(admin_addr: address): address acquires TokenRefs {
        get_metadata_address(admin_addr)
    }
}

