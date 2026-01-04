#[test_only]
module perps::fa_vault_test {
    use std::signer;
    use std::string;
    use aptos_framework::account;
    use aptos_framework::fungible_asset::{Self, Metadata};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::object::{Self, Object};
    use perps::fa_vault;

    /// Helper: Create a test FA token and return its metadata
    fun create_test_token(creator: &signer): Object<Metadata> {
        let creator_addr = signer::address_of(creator);

        // Create metadata object
        let constructor_ref = &object::create_named_object(creator, b"TEST_TOKEN");

        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            constructor_ref,
            std::option::none(), // max_supply
            string::utf8(b"Test Token"),
            string::utf8(b"TEST"),
            8, // decimals
            string::utf8(b""), // icon_uri
            string::utf8(b""), // project_uri
        );

        let metadata_obj = object::object_from_constructor_ref<Metadata>(constructor_ref);

        // Mint some tokens to creator for testing
        let mint_ref = fungible_asset::generate_mint_ref(constructor_ref);
        let fa = fungible_asset::mint(&mint_ref, 1000000000000); // 10000 tokens
        primary_fungible_store::deposit(creator_addr, fa);

        metadata_obj
    }

    #[test]
    fun test_fa_vault_initialize() {
        let admin = account::create_account_for_test(@0x123);

        // Initialize FA vault
        fa_vault::initialize(&admin);

        // Verify initialized
        let admin_addr = signer::address_of(&admin);
        assert!(fa_vault::is_initialized(admin_addr), 1);

        // Get vault address
        let vault_addr = fa_vault::get_vault_address(admin_addr);
        assert!(vault_addr != admin_addr, 2); // Should be different (resource account)
    }

    #[test]
    fun test_fa_vault_deposit_withdraw() {
        let admin = account::create_account_for_test(@0x123);
        let admin_addr = signer::address_of(&admin);

        // Initialize FA vault
        fa_vault::initialize(&admin);

        // Create test token
        let metadata = create_test_token(&admin);

        // Get vault address
        let vault_addr = fa_vault::get_vault_address(admin_addr);

        // Check initial balances
        let initial_admin_balance = fa_vault::balance_of(admin_addr, metadata);
        let initial_vault_balance = fa_vault::balance_of(vault_addr, metadata);
        assert!(initial_admin_balance == 1000000000000, 1); // 10000 tokens
        assert!(initial_vault_balance == 0, 2);

        // Deposit to vault
        let deposit_amount = 100000000; // 1 token
        fa_vault::vault_deposit(admin_addr, &admin, metadata, deposit_amount);

        // Check balances after deposit
        let admin_balance_after = fa_vault::balance_of(admin_addr, metadata);
        let vault_balance_after = fa_vault::balance_of(vault_addr, metadata);
        assert!(admin_balance_after == initial_admin_balance - deposit_amount, 3);
        assert!(vault_balance_after == deposit_amount, 4);

        // Withdraw from vault
        let withdraw_amount = 50000000; // 0.5 token
        fa_vault::vault_withdraw(admin_addr, admin_addr, metadata, withdraw_amount);

        // Check balances after withdraw
        let admin_balance_final = fa_vault::balance_of(admin_addr, metadata);
        let vault_balance_final = fa_vault::balance_of(vault_addr, metadata);
        assert!(admin_balance_final == admin_balance_after + withdraw_amount, 5);
        assert!(vault_balance_final == vault_balance_after - withdraw_amount, 6);
    }

    #[test]
    fun test_fa_vault_transfer_internal() {
        let admin = account::create_account_for_test(@0x123);
        let admin_addr = signer::address_of(&admin);
        let user = account::create_account_for_test(@0x456);
        let user_addr = signer::address_of(&user);

        // Initialize FA vault
        fa_vault::initialize(&admin);

        // Create test token
        let metadata = create_test_token(&admin);

        // Get vault address
        let vault_addr = fa_vault::get_vault_address(admin_addr);

        // Deposit to vault
        let deposit_amount = 100000000; // 1 token
        fa_vault::vault_deposit(admin_addr, &admin, metadata, deposit_amount);

        // Transfer from vault to user using transfer_internal
        let transfer_amount = 30000000; // 0.3 token
        fa_vault::transfer_internal(admin_addr, admin_addr, user_addr, metadata, transfer_amount);

        // Check balances
        let user_balance = fa_vault::balance_of(user_addr, metadata);
        let vault_balance = fa_vault::balance_of(vault_addr, metadata);
        assert!(user_balance == transfer_amount, 1);
        assert!(vault_balance == deposit_amount - transfer_amount, 2);
    }

    #[test]
    fun test_fa_vault_balance_functions() {
        let admin = account::create_account_for_test(@0x123);
        let admin_addr = signer::address_of(&admin);

        // Initialize FA vault
        fa_vault::initialize(&admin);

        // Create test token
        let metadata = create_test_token(&admin);

        // Check has_store
        assert!(fa_vault::has_store(admin_addr, metadata), 1);

        // Deposit to vault
        fa_vault::vault_deposit(admin_addr, &admin, metadata, 100000000);

        // Check vault_balance
        let vault_balance = fa_vault::vault_balance(admin_addr, metadata);
        assert!(vault_balance == 100000000, 2);
    }

    #[test]
    fun test_fa_vault_get_metadata() {
        let admin = account::create_account_for_test(@0x123);

        // Create test token
        let metadata = create_test_token(&admin);
        let metadata_addr = object::object_address(&metadata);

        // Get metadata from address
        let retrieved_metadata = fa_vault::get_metadata(metadata_addr);
        assert!(object::object_address(&retrieved_metadata) == metadata_addr, 1);
    }

    #[test]
    fun test_fa_vault_multi_user() {
        let admin = account::create_account_for_test(@0x123);
        let admin_addr = signer::address_of(&admin);
        let user1 = account::create_account_for_test(@0x456);
        let user1_addr = signer::address_of(&user1);
        let user2 = account::create_account_for_test(@0x789);
        let user2_addr = signer::address_of(&user2);

        // Initialize FA vault
        fa_vault::initialize(&admin);

        // Create test token and mint to users
        let metadata = create_test_token(&admin);

        // Transfer some tokens to users
        primary_fungible_store::transfer(&admin, metadata, user1_addr, 100000000);
        primary_fungible_store::transfer(&admin, metadata, user2_addr, 100000000);

        // Users deposit to vault
        fa_vault::vault_deposit(admin_addr, &user1, metadata, 50000000);
        fa_vault::vault_deposit(admin_addr, &user2, metadata, 30000000);

        // Check vault balance
        let vault_balance = fa_vault::vault_balance(admin_addr, metadata);
        assert!(vault_balance == 80000000, 1); // 50 + 30

        // Withdraw to user1
        fa_vault::vault_withdraw(admin_addr, user1_addr, metadata, 20000000);

        // Check balances
        let user1_balance = fa_vault::balance_of(user1_addr, metadata);
        assert!(user1_balance == 70000000, 2); // 100 - 50 + 20
    }
}
