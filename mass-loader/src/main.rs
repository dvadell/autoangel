//! autoangel-mass-loader: sends a month (or any span) of fake, seasonal metrics to
//! the Engine, with old timestamps, so a fresh install has something to show.
//!
//! The values stay between --min and --max. Nothing is anomalous: it is plain
//! history. Push odd values afterwards with `autoangel-cli`.

use clap::{Parser, ValueEnum};
use std::thread::sleep;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

#[derive(Clone, Copy, Debug, ValueEnum, PartialEq)]
enum Seasonality {
    /// Flat around the middle, with noise.
    None,
    /// A wave that repeats every day (peak at 14:00 UTC).
    Daily,
    /// The daily wave, lower on Saturday and Sunday.
    Weekly,
}

#[derive(Parser, Debug)]
#[command(name = "autoangel-mass-loader", version, about)]
struct Args {
    /// Metric name, for example `web_requests`.
    #[arg(long)]
    name: String,
    /// Lowest value.
    #[arg(long, allow_hyphen_values = true)]
    min: f64,
    /// Highest value.
    #[arg(long, allow_hyphen_values = true)]
    max: f64,
    /// Pattern: none, daily or weekly.
    #[arg(long, value_enum, required_unless_present = "every_hours")]
    seasonality: Option<Seasonality>,
    /// A wave that repeats every N hours (3 to 168), for example 12. Use it instead of
    /// --seasonality.
    #[arg(long, conflicts_with = "seasonality")]
    every_hours: Option<u32>,
    /// How many days of history to send.
    #[arg(long, default_value_t = 30)]
    days: u32,
    /// Seconds between two samples.
    #[arg(long, default_value_t = 300)]
    step: u64,
    /// Noise as a share of (max - min).
    #[arg(long, default_value_t = 0.03)]
    noise: f64,
    /// Label `job=<value>` on every sample.
    #[arg(long, default_value = "mass-loader")]
    job: String,
    /// Engine ingest endpoint.
    #[arg(
        long,
        env = "AUTOANGEL_INGEST_ENDPOINT",
        default_value = "http://127.0.0.1:9400/api/v1/push"
    )]
    endpoint: String,
    /// Engine ingest token.
    #[arg(
        long,
        env = "AUTOANGEL_INGEST_TOKEN",
        default_value = "ingest-dev",
        hide_env_values = true
    )]
    token: String,
    /// Samples per second to send at most (the Engine limits ingest, 50 by default).
    #[arg(long, default_value_t = 40)]
    rate: u32,
}

const HOUR_MS: i64 = 3_600_000;
const DAY_MS: i64 = 24 * HOUR_MS;

/// Small deterministic noise in [-1, 1], so two runs give the same data.
struct Noise(u64);

impl Noise {
    fn next(&mut self) -> f64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        ((self.0 >> 11) as f64 / (1u64 << 53) as f64) * 2.0 - 1.0
    }
}

/// The shape of the pattern at `ts_ms`, in [-1, 1].
fn shape(seasonality: Seasonality, ts_ms: i64) -> f64 {
    match seasonality {
        Seasonality::None => 0.0,
        Seasonality::Daily | Seasonality::Weekly => {
            let hour = ts_ms.rem_euclid(DAY_MS) as f64 / HOUR_MS as f64;
            // Peak at 14:00 UTC, low at 02:00.
            let wave = ((hour - 8.0) / 24.0 * std::f64::consts::TAU).sin();
            if seasonality == Seasonality::Weekly {
                // 1970-01-01 was a Thursday. 0 is Sunday, 6 is Saturday.
                let weekday = (ts_ms.div_euclid(DAY_MS) + 4).rem_euclid(7);
                if weekday == 0 || weekday == 6 {
                    return wave * 0.5 - 0.5;
                }
            }
            wave
        }
    }
}

/// A wave that repeats every `hours` hours, peaking at the start of each cycle.
fn cycle(hours: u32, ts_ms: i64) -> f64 {
    let period_ms = hours as i64 * HOUR_MS;
    (ts_ms.rem_euclid(period_ms) as f64 / period_ms as f64 * std::f64::consts::TAU).cos()
}

/// The pattern's name, for the log.
fn pattern_name(args: &Args) -> String {
    match (args.every_hours, args.seasonality) {
        (Some(hours), _) => format!("every {hours} hours"),
        (None, Some(s)) => format!("{s:?}"),
        (None, None) => "None".into(),
    }
}

fn value(args: &Args, ts_ms: i64, noise: &mut Noise) -> f64 {
    let middle = (args.max + args.min) / 2.0;
    let half = (args.max - args.min) / 2.0;
    let pattern = match (args.every_hours, args.seasonality) {
        (Some(hours), _) => cycle(hours, ts_ms),
        (None, Some(s)) => shape(s, ts_ms),
        (None, None) => 0.0,
    };
    let wave = pattern * half * 0.9;
    let jitter = noise.next() * args.noise * (args.max - args.min);
    (middle + wave + jitter).clamp(args.min, args.max)
}

fn valid(args: &Args) -> Result<(), String> {
    let name_ok = !args.name.is_empty()
        && args.name.chars().enumerate().all(|(i, c)| {
            c.is_ascii_alphabetic() || c == '_' || c == ':' || (i > 0 && c.is_ascii_digit())
        });
    if !name_ok {
        return Err("--name must look like a metric name: letters, digits, _ and :".into());
    }
    if let Some(hours) = args.every_hours {
        if !(3..=168).contains(&hours) {
            return Err("--every-hours must be from 3 to 168".into());
        }
        if args.step * 4 > hours as u64 * 3600 {
            return Err(
                "--step is too long for --every-hours: use at least 4 samples per cycle".into(),
            );
        }
    }
    if !args
        .job
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
    {
        return Err("--job may hold only letters, digits, _ and -".into());
    }
    if !(args.min.is_finite() && args.max.is_finite() && args.min < args.max) {
        return Err("--min must be lower than --max".into());
    }
    if args.step == 0 || args.days == 0 || args.rate == 0 {
        return Err("--step, --days and --rate must be above 0".into());
    }
    Ok(())
}

fn send(args: &Args, body: &str) -> Result<(), String> {
    for attempt in 1..=20u64 {
        match ureq::post(&args.endpoint)
            .timeout(Duration::from_secs(30))
            .set("Content-Type", "text/plain; version=0.0.4")
            .set("Authorization", &format!("Bearer {}", args.token))
            .send_string(body)
        {
            Ok(_) => return Ok(()),
            Err(ureq::Error::Status(429 | 503, _)) => sleep(Duration::from_millis(500 * attempt)),
            Err(ureq::Error::Status(code, _)) => {
                return Err(format!("the Engine answered HTTP {code}"))
            }
            Err(_) => return Err("could not reach the Engine".into()),
        }
    }
    Err("the Engine kept refusing (rate limit or overload)".into())
}

fn main() {
    let args = Args::parse();
    if let Err(message) = valid(&args) {
        eprintln!("error: {message}");
        std::process::exit(2);
    }
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis() as i64;
    let step_ms = args.step as i64 * 1000;
    let first = now_ms - args.days as i64 * DAY_MS;
    let total = ((now_ms - first) / step_ms) as usize;
    let batch = args.rate as usize;
    let mut noise = Noise(42);
    let mut body = String::new();
    let mut in_batch = 0;

    println!(
        "sending {total} samples of {} ({}) to {}",
        args.name,
        pattern_name(&args),
        args.endpoint
    );
    for n in 0..total {
        let ts = first + n as i64 * step_ms;
        let v = value(&args, ts, &mut noise);
        body.push_str(&format!(
            "{}{{job=\"{}\"}} {v:.4} {ts}\n",
            args.name, args.job
        ));
        in_batch += 1;
        if in_batch == batch || n + 1 == total {
            if let Err(message) = send(&args, &body) {
                eprintln!("error: {message} (after {n} samples)");
                std::process::exit(1);
            }
            body.clear();
            in_batch = 0;
            sleep(Duration::from_secs(1)); // at most `rate` samples per second
            if (n + 1) % (batch * 20) == 0 || n + 1 == total {
                println!("  {}/{total}", n + 1);
            }
        }
    }
    println!("done");
    println!(
        "The database summaries (hourly and per minute) only cover recent data and refresh on a\n\
         timer, so old data shows no chart until you refresh them. With the compose stack:\n\
         podman compose -f compose.stack.yml exec timescaledb sh -c \\\n\
         \"for v in samples_1m samples_1h; do psql -U autoangel -d autoangel -c \\\"CALL refresh_continuous_aggregate('\\$v', NULL, NULL);\\\"; done\""
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(seasonality: Seasonality) -> Args {
        Args::parse_from([
            "x",
            "--name",
            "m",
            "--min",
            "10",
            "--max",
            "50",
            "--seasonality",
            match seasonality {
                Seasonality::None => "none",
                Seasonality::Daily => "daily",
                Seasonality::Weekly => "weekly",
            },
        ])
    }

    #[test]
    fn values_stay_between_min_and_max() {
        for s in [Seasonality::None, Seasonality::Daily, Seasonality::Weekly] {
            let a = args(s);
            let mut noise = Noise(1);
            for n in 0..10_000 {
                let v = value(&a, n * 300_000, &mut noise);
                assert!((10.0..=50.0).contains(&v), "{v}");
            }
        }
    }

    #[test]
    fn daily_peaks_in_the_afternoon() {
        assert!(shape(Seasonality::Daily, 14 * HOUR_MS) > 0.99);
        assert!(shape(Seasonality::Daily, 2 * HOUR_MS) < -0.99);
    }

    #[test]
    fn weekends_are_lower() {
        // 1970-01-03 is a Saturday, 1970-01-05 a Monday.
        assert!(shape(Seasonality::Weekly, 2 * DAY_MS + 14 * HOUR_MS) <= 0.0);
        assert!(shape(Seasonality::Weekly, 4 * DAY_MS + 14 * HOUR_MS) > 0.99);
    }

    #[test]
    fn every_n_hours_repeats_every_n_hours() {
        assert!(cycle(12, 0) > 0.99);
        assert!(cycle(12, 6 * HOUR_MS) < -0.99);
        assert!((cycle(7, 3 * HOUR_MS) - cycle(7, 10 * HOUR_MS)).abs() < 1e-9);
    }

    #[test]
    fn every_hours_replaces_seasonality() {
        let a = Args::parse_from([
            "x",
            "--name",
            "m",
            "--min",
            "1",
            "--max",
            "9",
            "--every-hours",
            "12",
        ]);
        assert_eq!(a.every_hours, Some(12));
        assert!(valid(&a).is_ok());
        let mut a = a;
        a.every_hours = Some(2);
        assert!(valid(&a).is_err());
        let both = Args::try_parse_from([
            "x",
            "--name",
            "m",
            "--min",
            "1",
            "--max",
            "9",
            "--every-hours",
            "12",
            "--seasonality",
            "daily",
        ]);
        assert!(both.is_err());
    }

    #[test]
    fn bad_input_is_refused() {
        let mut a = args(Seasonality::None);
        a.min = 60.0;
        assert!(valid(&a).is_err());
    }
}
