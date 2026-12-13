#![deny(unsafe_code)]

//! The Engine's NIF library, loaded by `Autoangel.Native`.

/// Periods of a series of hourly means, in hours, strongest first.
#[rustler::nif(schedule = "DirtyCpu")]
fn detect_periods(values: Vec<f64>) -> Vec<usize> {
    autoangel_kernels::periods::detect(&values)
}

rustler::init!("Elixir.Autoangel.Native");
