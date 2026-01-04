module perps::math {
    use std::error;

    /// Fixed point precision: 1e8 (100000000)
    const PRECISION: u64 = 100000000;

    /// Error codes
    const E_DIVISION_BY_ZERO: u64 = 1;
    const E_OVERFLOW: u64 = 2;
    const E_UNDERFLOW: u64 = 3;

    /// Convert integer to fixed point
    public fun to_fixed(value: u64): u64 {
        value * PRECISION
    }

    /// Convert fixed point to integer (truncates)
    public fun from_fixed(value: u64): u64 {
        value / PRECISION
    }

    /// Multiply two fixed point numbers
    public fun mul_fixed(a: u64, b: u64): u64 {
        let product = (a as u128) * (b as u128);
        let result = product / (PRECISION as u128);
        // Check for overflow: result should fit in u64
        assert!(result <= 18446744073709551615, error::internal(E_OVERFLOW)); // max u64
        (result as u64)
    }

    /// Divide two fixed point numbers
    public fun div_fixed(a: u64, b: u64): u64 {
        assert!(b != 0, error::internal(E_DIVISION_BY_ZERO));
        let numerator = (a as u128) * (PRECISION as u128);
        let result = numerator / (b as u128);
        // Check for overflow: result should fit in u64
        assert!(result <= 18446744073709551615, error::internal(E_OVERFLOW)); // max u64
        (result as u64)
    }

    /// Add two fixed point numbers
    public fun add_fixed(a: u64, b: u64): u64 {
        a + b
    }

    /// Subtract two fixed point numbers
    public fun sub_fixed(a: u64, b: u64): u64 {
        assert!(a >= b, error::internal(E_UNDERFLOW));
        a - b
    }

    /// Calculate notional = margin * leverage
    /// All inputs and outputs are in fixed point
    public fun notional(margin: u64, leverage: u64): u64 {
        mul_fixed(margin, leverage)
    }

    /// Calculate return = (p_now - p_entry) / p_entry
    /// All inputs and outputs are in fixed point
    /// Note: This function is deprecated, use ret_signed instead
    public fun ret(p_now: u64, p_entry: u64): u64 {
        let (ret_val, _) = ret_signed(p_now, p_entry);
        ret_val
    }

    /// Calculate return with direction handling
    /// Returns fixed point value: positive if p_now > p_entry, negative representation if p_now < p_entry
    public fun ret_signed(p_now: u64, p_entry: u64): (u64, bool) {
        assert!(p_entry != 0, error::internal(E_DIVISION_BY_ZERO));
        if (p_now >= p_entry) {
            let diff = p_now - p_entry;
            let ret_val = div_fixed(diff, p_entry);
            (ret_val, true) // positive
        } else {
            let diff = p_entry - p_now;
            let ret_val = div_fixed(diff, p_entry);
            (ret_val, false) // negative
        }
    }

    /// Calculate PnL = direction * notional * ret(p_now, p_entry)
    /// Returns (pnl_value, is_positive) where pnl_value is absolute value in fixed point
    /// is_long: true for long position, false for short
    public fun pnl(is_long: bool, notional: u64, p_now: u64, p_entry: u64): (u64, bool) {
        let (ret_val, ret_is_positive) = ret_signed(p_now, p_entry);
        let pnl_abs = mul_fixed(notional, ret_val);
        
        if (is_long) {
            (pnl_abs, ret_is_positive) // long profit when price up, loss when price down
        } else {
            (pnl_abs, !ret_is_positive) // short profit when price down, loss when price up
        }
    }


    #[test_only]
    public fun test_to_fixed(): u64 {
        to_fixed(100)
    }

    #[test_only]
    public fun test_from_fixed(): u64 {
        from_fixed(10000000000)
    }
}
