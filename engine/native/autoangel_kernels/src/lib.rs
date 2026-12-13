#![deny(unsafe_code)]

#[cfg(all(feature = "test-panic", not(debug_assertions)))]
compile_error!("the test-panic feature is forbidden in release builds");

/// Placeholder boundary for kernels promoted by the M0 benchmark.
///
/// Kernel algorithms intentionally do not live in this scaffold. They will be
/// added only after the benchmark records a promotion decision.
pub mod kernel {
    /// Identifies the scaffold library without retaining process state.
    pub const NAME: &str = "autoangel_kernels";

    /// Names of kernels promoted by the M0 benchmark.
    ///
    /// This must remain empty while the Elixir implementations are selected.
    /// A future promotion must add the Rust implementation, score-bounds and
    /// determinism properties, and state round-trip coverage in the same change.
    pub const PROMOTED_KERNELS: &[&str] = &[];
}

/// Period detection with the `augurs` periodogram.
pub mod periods {
    use augurs::seasons::{Detector, PeriodogramDetector};

    /// The periods (in samples) the periodogram finds in `values`, strongest
    /// first. Fewer than 8 values, values that are not finite, or values that
    /// never change give none.
    pub fn detect(values: &[f64]) -> Vec<usize> {
        if values.len() < 8 || values.iter().any(|v| !v.is_finite()) {
            return Vec::new();
        }
        let first = values[0];
        if values.iter().all(|v| (*v - first).abs() < 1.0e-12) {
            return Vec::new();
        }
        PeriodogramDetector::default()
            .detect(values)
            .into_iter()
            .map(|p| p as usize)
            .collect()
    }
}

#[cfg(feature = "nif")]
mod nif {
    #[rustler::nif]
    fn scaffold() -> String {
        "ok".to_owned()
    }

    rustler::init!("Elixir.Autoangel.Kernel.Nif");
}

#[cfg(all(test, feature = "test-panic"))]
mod panic_tests {
    #[test]
    #[should_panic(expected = "autoangel test panic")]
    fn sentinel_panics_only_when_explicitly_enabled() {
        panic!("autoangel test panic");
    }
}

#[cfg(test)]
mod tests {
    use proptest::prelude::*;

    #[test]
    fn periodogram_finds_a_daily_period_in_hourly_data() {
        let values: Vec<f64> = (0..672)
            .map(|h| (2.0 * std::f64::consts::PI * h as f64 / 24.0).sin())
            .collect();
        let found = crate::periods::detect(&values);
        // The periodogram works in whole frequency bins, so it is off by a sample or two.
        assert!(
            found.iter().any(|p| (23..=25).contains(p)),
            "found {found:?}"
        );
    }

    #[test]
    fn periodogram_gives_nothing_for_flat_or_short_data() {
        assert!(crate::periods::detect(&[1.0; 100]).is_empty());
        assert!(crate::periods::detect(&[1.0, 2.0, 3.0]).is_empty());
    }

    #[test]
    fn exposes_plain_library_module_without_a_nif() {
        assert_eq!(crate::kernel::NAME, "autoangel_kernels");
    }

    // Task 4.3 is intentionally skipped because M0 promoted no kernels.
    // This guard prevents a future promotion from silently bypassing the
    // required Rust score-bounds property.
    #[test]
    fn score_bounds_property_is_skipped_without_promoted_kernels() {
        assert!(crate::kernel::PROMOTED_KERNELS.is_empty());
    }

    // **Validates: Requirements 49.2, 47.6**
    // Property 46: Kernel calls are deterministic (Rust mirror).
    // M0 promoted no kernels, so this guard is the appropriate test until a
    // promoted implementation exists. A future promotion must replace the
    // guard with a property that invokes that kernel twice for each input.
    proptest! {
        #[test]
        fn determinism_property_is_skipped_without_promoted_kernels(
            _input in any::<u64>()
        ) {
            prop_assert!(
                crate::kernel::PROMOTED_KERNELS.is_empty(),
                "a promoted kernel requires a Rust determinism property test"
            );
        }
    }

    #[test]
    fn golden_fixture_policy_is_guarded_without_promoted_kernels() {
        const GOLDEN_POLICY: &str = include_str!("../tests/data/README.md");

        assert!(crate::kernel::PROMOTED_KERNELS.is_empty());
        assert!(GOLDEN_POLICY.contains("anomaly scores: absolute deviation"));
        assert!(GOLDEN_POLICY.contains("expected-range bounds: relative deviation"));
        assert!(GOLDEN_POLICY.contains("kernel, dataset path"));
    }

    // **Validates: Requirements 49.2**
    // Property 42: Checkpoint round trip (Rust mirror).
    // The shared state contract is implemented by Autoangel.Kernel.State in
    // Elixir while M0 selects no Rust kernel. Keep this property as a guard so
    // a future promotion cannot omit Rust state encode/decode coverage. It
    // must be replaced with generated valid shared-contract states and an
    // encode/decode round trip before PROMOTED_KERNELS becomes non-empty.
    proptest! {
        #[test]
        fn state_round_trip_property_is_skipped_without_promoted_kernels(
            _state_seed in any::<u64>()
        ) {
            prop_assert!(
                crate::kernel::PROMOTED_KERNELS.is_empty(),
                "a promoted kernel requires Rust state encode/decode coverage"
            );
        }
    }
}
