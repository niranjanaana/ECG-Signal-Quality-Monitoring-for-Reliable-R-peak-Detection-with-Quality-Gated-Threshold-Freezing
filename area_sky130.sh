#!/bin/bash
# usage: SKY130_LIB=<lib> area_sky130.sh <project_dir> <label> [SQI_ENABLE]
D=$1; L=$2; SQI=${3:-1}
LIB=${SKY130_LIB:?set SKY130_LIB to sky130_fd_sc_hd__tt_025C_1v80.lib}
cat > /tmp/area_$L.ys <<EOT
read_verilog -sv $D/rtl/sqi_monitor.v $D/rtl/adaptive_threshold.v $D/rtl/rpeak_detector.v $D/rtl/rr_interval_counter.v $D/rtl/bpm_calculator.v $D/rtl/ecg_sqi_top.v
chparam -set SQI_ENABLE $SQI ecg_sqi_top
hierarchy -check -top ecg_sqi_top
synth -flatten -top ecg_sqi_top
dfflegalize -cell \$_DFF_PN0_ 01 -cell \$_DFF_PN1_ 01
dfflibmap -liberty $LIB
abc -liberty $LIB
opt_clean -purge
tee -o /tmp/area_$L.txt stat -liberty $LIB
EOT
yosys -q /tmp/area_$L.ys >/dev/null 2>&1
echo "== $L (SQI_ENABLE=$SQI)"; grep -E "Number of cells|Chip area|sky130_fd_sc_hd__(dfrtp|dfstp|mux2|edf)" /tmp/area_$L.txt
