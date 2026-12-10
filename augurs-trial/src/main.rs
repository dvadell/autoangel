//! Trial: how do the `augurs` crates do on the demo data?
//!
//! Reads dataset files written by `augurs-trial/export.py` (points, training length,
//! planted or labelled events) and tries three things:
//!
//!   1. `augurs-seasons`: does the periodogram find the daily / weekly period?
//!   2. `augurs-mstl` + `augurs-ets`: fit on past data, forecast the next day with a
//!      prediction interval, flag points outside it (rolling, refit once a day).
//!   3. `augurs-changepoint`: BOCPD on the MSTL remainder, to see level shifts.
//!
//! An event is a run of at least `MIN_RUN` flagged points. It is a hit when it overlaps a
//! known event (plus or minus one hour), and an extra otherwise.

use augurs::changepoint::{Detector as _, NormalGammaDetector};
use augurs::ets::AutoETS;
use augurs::mstl::MSTLModel;
use augurs::prelude::*;
use augurs::seasons::{Detector as _, PeriodogramDetector};
use serde::Deserialize;
use std::time::Instant;

const MIN_RUN: usize = 3;
const SLACK_MS: i64 = 3_600_000;

#[derive(Deserialize)]
struct Dataset {
    name: String,
    step_ms: i64,
    train: usize,
    points: Vec<(i64, f64)>,
    truth: Vec<(String, i64, i64)>,
}

fn main() {
    for path in std::env::args().skip(1) {
        let data: Dataset = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
        run(&data);
    }
}

fn run(d: &Dataset) {
    let values: Vec<f64> = d.points.iter().map(|p| p.1).collect();
    let per_day = (86_400_000 / d.step_ms) as usize;
    println!(
        "\n=== {} ({} points, step {} min, train {}) ===",
        d.name,
        values.len(),
        d.step_ms / 60_000,
        d.train
    );
    println!(
        "samples per day: {per_day}; known events: {}",
        d.truth.len()
    );

    // 1. seasonality
    let t = Instant::now();
    let found = PeriodogramDetector::default().detect(&values[..d.train]);
    println!("[seasons] periods found in the training data (in samples, strongest first): {:?} ({:.1} ms)", found, ms(t));
    let raw = pick_periods(&found, d.train);
    println!(
        "[seasons] raw periods used: {raw:?}  (day = {per_day}, week = {})",
        per_day * 7
    );
    // The periodogram works in whole frequency bins, so its period can be off by a few
    // samples. Snap a period to the day or the week when it is within 15% of one.
    let snapped: Vec<usize> = raw.iter().map(|p| snap(*p, per_day)).collect();
    println!("[seasons] snapped to day/week: {snapped:?}");

    for (tag, periods) in [("raw period", &raw), ("snapped period", &snapped)] {
        for level in [0.99, 0.999] {
            let t = Instant::now();
            let flags = rolling_flags(&values, d.train, per_day, periods, level);
            let took = ms(t);
            report(
                &format!("mstl+ets {tag}, interval {level}"),
                d,
                &flags,
                took,
            );
        }
    }

    // 3. changepoints on the remainder
    let t = Instant::now();
    let model = MSTLModel::new(snapped.clone(), AutoETS::non_seasonal().into_trend_model());
    match model.fit(&values) {
        Ok(fit) => {
            let rem: Vec<f64> = fit.fit().remainder().iter().map(|v| *v as f64).collect();
            let scale = mad(&rem).max(1e-9);
            let z: Vec<f64> = rem.iter().map(|v| v / scale).collect();
            let cps = NormalGammaDetector::default().detect_changepoints(&z);
            let live: Vec<usize> = cps.iter().copied().filter(|c| *c >= d.train).collect();
            println!("[changepoint] BOCPD on the MSTL remainder: {} changepoints, {} in the live part ({:.1} ms)", cps.len(), live.len(), ms(t));
            for (name, a, b) in &d.truth {
                let near = live
                    .iter()
                    .filter(|c| {
                        d.points[**c].0 >= a - SLACK_MS * 6 && d.points[**c].0 <= b + SLACK_MS * 6
                    })
                    .count();
                println!("    {name}: {near} changepoint(s) within 6 h");
            }
        }
        Err(e) => println!("[changepoint] MSTL fit failed: {e}"),
    }
}

fn snap(p: usize, per_day: usize) -> usize {
    for target in [per_day, per_day * 7] {
        if (p as f64 - target as f64).abs() <= 0.15 * target as f64 {
            return target;
        }
    }
    p
}

fn pick_periods(found: &[u32], train: usize) -> Vec<usize> {
    let mut out: Vec<usize> = Vec::new();
    for p in found.iter().map(|p| *p as usize) {
        if p >= 4 && p * 2 <= train && !out.contains(&p) {
            out.push(p);
        }
        if out.len() == 2 {
            break;
        }
    }
    out.sort();
    out
}

/// Refit once per `refit` samples on everything before, forecast the next block, and
/// flag the points outside the interval.
fn rolling_flags(
    values: &[f64],
    train: usize,
    refit: usize,
    periods: &[usize],
    level: f64,
) -> Vec<bool> {
    let mut flags = vec![false; values.len()];
    let mut start = train;
    while start < values.len() {
        let end = (start + refit).min(values.len());
        let model = MSTLModel::new(periods.to_vec(), AutoETS::non_seasonal().into_trend_model());
        let usable: Vec<usize> = periods.iter().copied().filter(|p| p * 2 <= start).collect();
        if usable.len() == periods.len() {
            if let Ok(fit) = model.fit(&values[..start]) {
                if let Ok(fc) = fit.predict(end - start, level) {
                    if let Some(iv) = fc.intervals {
                        for k in 0..(end - start) {
                            let v = values[start + k];
                            flags[start + k] = v < iv.lower[k] || v > iv.upper[k];
                        }
                    }
                }
            }
        }
        start = end;
    }
    flags
}

fn report(label: &str, d: &Dataset, flags: &[bool], took_ms: f64) {
    let mut events: Vec<(usize, usize)> = Vec::new();
    let mut i = 0;
    while i < flags.len() {
        if flags[i] {
            let s = i;
            while i < flags.len() && flags[i] {
                i += 1;
            }
            if i - s >= MIN_RUN {
                events.push((s, i - 1));
            }
        } else {
            i += 1;
        }
    }
    let overlaps = |e: &(usize, usize), a: i64, b: i64| {
        d.points[e.0].0 <= b + SLACK_MS && d.points[e.1].0 >= a - SLACK_MS
    };
    let mut hits = Vec::new();
    for (name, a, b) in &d.truth {
        hits.push((name.as_str(), events.iter().any(|e| overlaps(e, *a, *b))));
    }
    let extras = events
        .iter()
        .filter(|e| !d.truth.iter().any(|(_, a, b)| overlaps(e, *a, *b)))
        .count();
    let flagged = flags.iter().filter(|f| **f).count();
    println!("[{label}] flagged {flagged} points in {} events; found {:?}; extras {extras}; {took_ms:.0} ms", events.len(), hits);
}

fn mad(v: &[f64]) -> f64 {
    let mid = median(v);
    median(&v.iter().map(|x| (x - mid).abs()).collect::<Vec<_>>()) * 1.4826
}

fn median(v: &[f64]) -> f64 {
    let mut s = v.to_vec();
    s.sort_by(|a, b| a.partial_cmp(b).unwrap());
    s[s.len() / 2]
}

fn ms(t: Instant) -> f64 {
    t.elapsed().as_secs_f64() * 1000.0
}
