//==============================================================================
// rpeak_detector.v  -  Three-sample local-maximum R-peak detector
//------------------------------------------------------------------------------
//   Peak condition : x[n-1] < x[n]  AND  x[n] >= x[n+1]  AND  x[n] > TH
//   Accepted R-peak: peak condition AND sample_valid AND sqi_good AND refractory==0
//                    (sample_valid & sqi_good arrive here as 'ce')
//
// x[n+1] is the incoming sample, so a peak is reported one sample after it
// occurs (one-sample confirmation delay).
//
// The 3-sample window shifts on every valid sample (not only when ce=1) so the
// local-maximum test never compares stale samples after a poor-signal gap.
// The refractory counter runs on every valid sample (it is physical time);
// the time-since-peak / decay counters run only when ce=1.
//
// The module does NOT own the threshold; it receives 'th' and reports
//   cand_valid / cand_amp  : a non-refractory local maximum (signal OR noise
//                            candidate) - used by adaptive_threshold
//   decay_evt              : no beat for RR_TIMEOUT samples -> decay request
//   adaptation_condition   : cand_valid | decay_evt  (used in update_en)
//
// AREA NOTES (behaviour identical to the previous version):
//  * x[n-1] is only ever used in the test x[n-1] < x[n].  That comparison is
//    made once, when x[n] is loaded, and stored in a single flag 'rise'
//    (replaces a 12-bit register).
//  * Counters are sized from their parameters instead of a fixed 16 bits.
//  * th is DATA_W bits (the threshold never leaves the sample range).
//==============================================================================
module rpeak_detector #(
    parameter DATA_W       = 12,
    parameter REFRACTORY   = 50,    // samples ignored after an accepted peak (~200 ms @250 Hz)
    parameter RR_TIMEOUT   = 375,   // samples without a beat before decay starts (~1.5 s)
    parameter DECAY_PERIOD = 64     // samples between successive decay events
)(
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_valid,
    input  wire                         ce,            // sample_valid & sqi_good
    input  wire signed [DATA_W-1:0]     sample_in,
    input  wire signed [DATA_W-1:0]     th,

    output wire                         r_peak,        // accepted R-peak pulse
    output wire                         cand_valid,
    output wire signed [DATA_W-1:0]     cand_amp,
    output wire                         decay_evt,
    output wire                         adaptation_condition
);
    localparam RW = (REFRACTORY   > 1) ? $clog2(REFRACTORY + 1) : 1;  // refr_cnt   0..REFRACTORY
    // One counter 'since_peak' does both jobs:  0..RR_TIMEOUT-1 counts samples since
    // the last peak; after that it runs RR_TIMEOUT .. RR_TIMEOUT+DECAY_PERIOD-1 and
    // wraps back to RR_TIMEOUT.  (u - RR_TIMEOUT) is exactly the old decay_cnt.
    localparam LAST = RR_TIMEOUT + DECAY_PERIOD - 1;
    localparam SW   = $clog2(LAST + 1);

    // Window: x_n = x[n], sample_in = x[n+1], rise = (x[n-1] < x[n])
    reg signed [DATA_W-1:0] x_n;
    reg                     rise;
    reg [1:0]               fill;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x_n  <= {DATA_W{1'b0}};
            rise <= 1'b0;
            fill <= 2'd0;
        end else if (sample_valid) begin
            rise <= lt;      // old x[n] vs new x[n]  == x[n-1] < x[n] next time
            x_n  <= sample_in;
            if (fill != 2'd2) fill <= fill + 1'b1;
        end
    end

    wire lt        = (x_n < sample_in);
    wire local_max = (fill == 2'd2) && rise && !lt;

    reg [RW-1:0] refr_cnt;       // refractory down-counter
    reg [SW-1:0] since_peak;     // samples since last accepted peak (saturates)

    wire refractory = (refr_cnt != {RW{1'b0}});

    assign cand_valid = sample_valid & local_max & ~refractory;
    assign cand_amp   = x_n;
    assign r_peak     = ce & local_max & ~refractory & (x_n > th);

    assign decay_evt  = ce & (since_peak == LAST);
    assign adaptation_condition = cand_valid | decay_evt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            refr_cnt   <= {RW{1'b0}};
            since_peak <= {SW{1'b0}};
        end else begin
            // Refractory is physical time: it keeps counting on every valid
            // sample, even during poor signal (otherwise it would stay frozen
            // across a noise burst and swallow the first good beat afterwards).
            if (r_peak)                          refr_cnt <= REFRACTORY;
            else if (sample_valid && refractory) refr_cnt <= refr_cnt - 1'b1;

            // Missing-beat timer: counts only trustworthy samples (ce=1)
            if (ce) begin
                if (r_peak)                   since_peak <= {SW{1'b0}};
                else if (since_peak == LAST)  since_peak <= RR_TIMEOUT;     // next decay period
                else                          since_peak <= since_peak + 1'b1;
            end
        end
    end
endmodule
