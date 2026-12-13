#!/bin/bash
# usage: run_all.sh <rtl_dir>
RTL=$1; pass=0; fail=0
run() { # $1 = iverilog -P args, rest = plusargs
  local P="$1"; shift
  iverilog -g2012 $P -o d.vvp ref/*.v $RTL/*.v tb_diff.v || { echo COMPILE-FAIL "$P"; fail=$((fail+1)); return; }
  out=$(vvp d.vvp "$@" | grep -E "RESULT|EQUIVALENT|DIFFERENT|MISMATCH")
  if echo "$out" | grep -q "^EQUIVALENT"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL [$P] $*"; echo "$out" | head -6; fi
}
for sqi in 1 0; do
 for mode in 0 1 2; do
  for seed in 1 2 3 4; do
    run "-Ptb_diff.SQI=$sqi" +MODE=$mode +SEED=$seed +NS=25000
  done
 done
 run "-Ptb_diff.SQI=$sqi" +MODE=0 +SEED=11 +NS=40000 +MINSP=1 +MAXSP=3      # back-to-back valid samples
 run "-Ptb_diff.SQI=$sqi" +MODE=2 +SEED=12 +NS=40000 +MINSP=1 +MAXSP=2
 run "-Ptb_diff.SQI=$sqi" +MODE=0 +SEED=13 +NS=40000 +RSTS=1                  # random mid-run resets
 run "-Ptb_diff.SQI=$sqi" +MODE=2 +SEED=14 +NS=40000 +RSTS=1 +MINSP=1 +MAXSP=30
 run "-Ptb_diff.SQI=$sqi" +MODE=0 +SEED=15 +NS=30000 +AMP=40
done
# parameter variations (SQI on)
run "-Ptb_diff.TH_SHIFT=2" +MODE=0 +SEED=21 +NS=30000
run "-Ptb_diff.TH_SHIFT=3 -Ptb_diff.TH_MIN=60" +MODE=2 +SEED=22 +NS=30000
run "-Ptb_diff.FS=360" +MODE=0 +SEED=23 +NS=30000
run "-Ptb_diff.FS=125 -Ptb_diff.MAX_RR=300" +MODE=0 +SEED=24 +NS=30000
run "-Ptb_diff.W=8 -Ptb_diff.NOISE_TH=3000 -Ptb_diff.N_CLEAN=3" +MODE=0 +SEED=25 +NS=30000
run "-Ptb_diff.W=32 -Ptb_diff.NOISE_TH=20000 -Ptb_diff.N_CLEAN=1" +MODE=2 +SEED=26 +NS=30000
run "-Ptb_diff.FLAT_LEN=16 -Ptb_diff.SAT_LIMIT=1 -Ptb_diff.FLAT_TH=4" +MODE=0 +SEED=27 +NS=30000
run "-Ptb_diff.REFR=30 -Ptb_diff.RRTO=200 -Ptb_diff.DECP=32" +MODE=0 +SEED=28 +NS=30000
run "-Ptb_diff.SPKI_INIT=-300 -Ptb_diff.NPKI_INIT=-1000 -Ptb_diff.TH_MIN=-2000" +MODE=2 +SEED=29 +NS=30000
run "-Ptb_diff.BPM_MIN=40 -Ptb_diff.BPM_MAX=200" +MODE=0 +SEED=30 +NS=30000
# directed R-R ranges: >255 BPM overflow corner (rr 50..75) and ~30 BPM / MAX_RR corner (rr 480..520)
for sqi in 1 0; do
 for seed in 31 32 33; do
  run "-Ptb_diff.SQI=$sqi" +MODE=0 +SEED=$seed +NS=40000 +RRMODE=1
  run "-Ptb_diff.SQI=$sqi" +MODE=0 +SEED=$seed +NS=40000 +RRMODE=2
 done
done
echo "regression: $pass passed, $fail failed"
