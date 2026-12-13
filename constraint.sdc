# TEMPLATE (untested): 10 MHz is far above what this design needs (fs = 250 Hz);
# pick the clock that matches your system.
create_clock -name clk -period 100.0 [get_ports clk]
