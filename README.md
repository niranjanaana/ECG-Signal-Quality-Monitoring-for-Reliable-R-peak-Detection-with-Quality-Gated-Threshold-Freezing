# Hardware-efficient ECG signal-quality monitoring with Threshold Freeze

Verilog-2001 RTL (+ SystemVerilog `$clog2`, compile with `-g2012`).  **Design/RTL stage, simulated on synthetic data only.**

## Files
| File | Role |
|---|---|
| `rtl/sqi_monitor.v` | Flat-line, saturation, noise checks, recovery after N clean windows |
| `rtl/adaptive_threshold.v` | SPKI / NPKI / TH registers; **hold when `update_en = 0`** (the freeze) |
| `rtl/rpeak_detector.v` | 3-sample local max, TH compare, refractory, missing-beat decay timer |
| `rtl/rr_interval_counter.v` | R-R between accepted peaks; discards intervals touched by poor signal |
| `rtl/bpm_calculator.v` | BPM = 60 x fs / R-R with a sequential divider and plausibility check |
| `rtl/ecg_sqi_top.v` | Integration. `SQI_ENABLE=1` proposed design, `0` baseline without SQI |
| `tb/tb_ecg_sqi_top.v` | Self-checking testbench: freeze build vs baseline on the same stimulus |
| `synth.ys`, `orfs/*` | Yosys check script; OpenROAD config **templates** (not run) |

## Key equations (as on your slides)
```
ce        = sample_valid & sqi_good
update_en = sample_valid & sqi_good & adaptation_condition
adaptation_condition = (non-refractory local max) | missing-beat decay event
Accepted R-peak = (x[n-1] < x[n]) & (x[n] >= x[n+1]) & (x[n] > TH) & ce & ~refractory
BPM = 60 * fs / samples_between_accepted_peaks
```

## Run
```
make sim          # beats at 100 % amplitude
make sim_small    # beats at 50 % amplitude
make wave         # GTKWave on ecg_sqi.vcd
make synth        # Yosys generic synthesis check
make equiv        # cycle-accurate comparison against the original RTL (verify/ref)
make area         # sky130hd mapped cell area, needs SKY130_LIB=<sky130_fd_sc_hd__tt_025C_1v80.lib>
```

## Area optimisation (placement / floorplan + RTL)
Cell area after Yosys + ABC mapping to sky130_fd_sc_hd (tt_025C_1v80), same flow before and after:

| Build | Original | Now | Change |
|---|---|---|---|
| `SQI_ENABLE=1` (proposed) | 18,214 um^2 (301 flops) | 9,489 um^2 (154 flops) | -48 % |
| `SQI_ENABLE=0` (baseline) | 13,678 um^2 | 6,909 um^2 | -49 % |

Estimated core area (cell area / `CORE_UTILIZATION`): ~60,700 um^2 originally (util 30) -> ~17,250 um^2
(util 55), about 3.5x smaller. This is arithmetic on the synthesis area, **not an OpenROAD result**.

* `orfs/config.mk`: `CORE_UTILIZATION` 30 -> 55, `PLACE_DENSITY` 0.55 -> 0.62 (must stay above the
  utilisation), `ABC_AREA=1`, timing-driven placement off (the 100 ns clock is very relaxed). Sweep 50-65.
* RTL, behaviour bit-identical: counters sized to what they count (were all 16 bit); threshold register
  removed (TH is a function of SPKI/NPKI); SPKI/NPKI 12 bit instead of 14; one add/sub per level register;
  1-bit `rise` flag instead of a 12-bit `x[n-1]` register; decay counter merged into the since-peak counter;
  constant numerator ROM and a single compare/subtract in the BPM divider; |dx| negate folded into the
  noise accumulator carry-in.
* **Assumption introduced:** `bpm_calculator` reads the divisor straight from `rr_samples` instead of a
  private copy. That is safe because two R-R pulses are >= `REFRACTORY` clocks apart and `REFRACTORY` (50)
  is much larger than the 14-cycle division. Re-check it if you shrink `REFRACTORY` below ~20.
* `bpm` still has `BPM_W` = 10 pins, but only the low 8 bits are driven by logic (BPM_MAX = 240).
* Equivalence: `make equiv` runs 56 simulations of the original and new top side by side
  (synthetic ECG with random R-R, noise/flat/saturation phases, random full-range data, back-to-back sample
  timing, mid-run resets, 10 parameter variations, both `SQI_ENABLE` values) and compares every output on
  every clock: 0 mismatches. Deliberately broken copies of the RTL are caught by the same test.

## What was actually verified (Icarus Verilog 12, Yosys 0.x generic synth)
* All modules compile; Yosys synthesizes `ecg_sqi_top` with 0 check problems. (No OpenROAD run, so **no real placed/routed area, timing or power numbers exist yet**.)
* Testbench, synthetic ECG (75 BPM, fs = 250 Hz): clean -> 600-sample full-scale noise burst -> clean -> flat-line -> clean -> saturation -> clean.
  * Flat-line, saturation and noise flags assert in their phases; `sqi_good` drops and recovers.
  * Freeze build: threshold changes 447 -> 518 over the burst (rises only during the <= W-sample detection delay), baseline 447 -> 714.
  * 100 % amplitude: both builds keep 6/6 post-noise beats (the noise did not push the threshold above the R-peaks).
  * 50 % amplitude: freeze build 6/6, baseline 3/6 post-noise beats.
  * These counts apply to this synthetic stimulus and these parameters only. They are not evidence about real ECG.

## Known limitations (worth stating in the report)
1. **Detection delay.** The noise check is a block window (W = 16), so up to W samples of noise reach the threshold and one false peak (and one wrong BPM) can be emitted before `sqi_good` falls. Fix if needed: delay the sample path into the detector by W samples, or use a sliding-window noise sum.
2. **Recovery delay.** `sqi_good` returns after N_CLEAN clean windows, so a beat right after a burst can be lost.
3. **Noise metric vs strong QRS.** sum|dx| also grows with QRS slopes; `NOISE_TH`, `W` must be tuned on real data (e.g. MIT-BIH NST, BUT QDB).
4. **Flat-line is only a possible lead-off indication**, no dedicated lead-off pin is used.
5. **Missing-beat decay** (`RR_TIMEOUT`, `DECAY_PERIOD`) is my addition so the baseline can recover without searchback; it is frozen too when the signal is poor. Remove or replace it if your baseline algorithm already has a recovery rule.
6. Clock-enable is implemented as flop enables in RTL; any power saving must be measured after synthesis/place-and-route.
7. Parameters are untuned starting values, widths are not minimised.
