# TEMPLATE for OpenROAD-flow-scripts (not run here - OpenROAD is not installed in the
# environment this was prepared in). Copy to
#   flow/designs/<platform>/ecg_sqi/config.mk
# Run the baseline too: same file with  -P SQI_ENABLE=0  (or a wrapper) to compare
# area / timing / power under the SAME PDK and constraints.
export DESIGN_NAME     = ecg_sqi_top
export PLATFORM        = sky130hd          # or nangate45 / asap7
export VERILOG_FILES   = $(sort $(wildcard $(DESIGN_HOME)/src/$(DESIGN_NICKNAME)/*.v))
export SDC_FILE        = $(DESIGN_HOME)/$(PLATFORM)/$(DESIGN_NICKNAME)/constraint.sdc

#------------------------------------------------------------------------------
# AREA-DRIVEN FLOORPLAN / PLACEMENT
#
# Core area = (total std-cell area) / CORE_UTILIZATION.  The old value of 30 left
# 70 % of the core empty, i.e. the die was ~3.3x larger than the logic needs.
# For a ~9.5k um^2 design this is small enough that 55 % is a safe starting
# point; sweep 50 / 55 / 60 / 65 and keep the highest value that still routes
# with 0 DRC violations and no congestion overflow.  (Synthesis area does not
# include tap cells, clock buffers, hold/repair buffers or fillers, so the final
# cell area will be somewhat above the synthesis number - the utilisation is
# applied to the SYNTHESIS area.)
#------------------------------------------------------------------------------
export CORE_UTILIZATION = 55
export CORE_ASPECT_RATIO = 1

# Global-placement target density must be HIGHER than the utilisation, otherwise the
# placer deliberately spreads cells out and wastes wire length.  Rule of thumb:
# utilisation + 0.05 .. 0.10 for an evenly filled core (higher = cells bunch into one blob
# with empty space around it, which is what a 30 %% core with density 0.55 looked like).  (Was 0.55 with util 30, i.e. cells spread to 55 %
# inside a core that was only 30 % full.)  Raise/lower together with CORE_UTILIZATION.
export PLACE_DENSITY    = 0.62

# Smallest-area mapping instead of the default speed-oriented ABC script.
export ABC_AREA         = 1

# The clock is very relaxed (see constraint.sdc), so timing-driven placement only
# adds buffers and area.  Keep routability-driven placement on.
export GPL_TIMING_DRIVEN      = 0
export GPL_ROUTABILITY_DRIVEN = 1
