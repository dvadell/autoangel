# Detection

How the Engine decides a value is abnormal. Source: `engine/apps/autoangel_core/lib/autoangel/kernel/scoring.ex` and `detect/decision.ex`.

- A new series is judged with no setup.
- The reference is the median of the last 256 values. With a seasonal pattern, it is the median of the same hour's cell.
- The spread is the median absolute deviation (MAD), with a small floor.
- `z = |value - middle| / scale`. `score = 100 * (1 - 2^(-z/3))`. So `z` 3 scores 50, 6 scores 75, 9 scores 87.5.
- A value is anomalous when the score is at least `100 - 25 * sensitivity`. Sensitivity 0.5 gives 87.5.
- One odd value alone opens no anomaly.
- The normal range shown in the Console is the same formula run backwards.

## Detector plugins

- Each algorithm is one module that declares `Autoangel.Detector`. The default is `robust`.
- `AUTOANGEL_DETECTOR` picks one. An unknown name stops the Engine at start, and the log names the setting.
- `scoring_test` and `detector_test` check that `robust` equals the reference kernel.

## Not yet judged

- A series with too few values does not get an alert. How many it needs is set in the code, not here. (unchecked)
