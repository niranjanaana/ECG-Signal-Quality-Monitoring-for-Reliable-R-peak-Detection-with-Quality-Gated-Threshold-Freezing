# Icarus Verilog + GTKWave flow
RTL = rtl/sqi_monitor.v rtl/adaptive_threshold.v rtl/rpeak_detector.v \
      rtl/rr_interval_counter.v rtl/bpm_calculator.v rtl/ecg_sqi_top.v
TB  = tb/tb_ecg_sqi_top.v

all: sim

sim:                      # default scenario: beat amplitude 100 %
	iverilog -g2012 -o sim.vvp $(RTL) $(TB)
	vvp sim.vvp +AMP_PCT=100

sim_small:                # small beats (50 %): where the baseline loses beats after the burst
	iverilog -g2012 -o sim.vvp $(RTL) $(TB)
	vvp sim.vvp +AMP_PCT=50

wave:
	gtkwave ecg_sqi.vcd &

synth:                    # technology-independent Yosys check
	yosys -q -l yosys.log synth.ys

equiv:                    # cycle-accurate comparison against the original (pre-optimisation) RTL
	cd verify && ./run_all.sh ../rtl

area:                     # sky130hd mapped cell area (needs SKY130_LIB=/path/to/sky130_fd_sc_hd__tt_025C_1v80.lib)
	./scripts/area_sky130.sh . opt 1
	./scripts/area_sky130.sh . opt_nosqi 0

clean:
	rm -f sim.vvp ecg_sqi.vcd yosys.log
