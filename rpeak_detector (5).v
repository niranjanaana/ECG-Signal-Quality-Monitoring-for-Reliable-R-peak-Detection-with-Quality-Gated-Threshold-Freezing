//==============================================================================
// rpeak_detector_ref.v  -  Three-sample local-maximum R-peak detector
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
//                            candidate) - used by adaptive_threshold_ref
//   decay_evt              : no beat for RR_TIMEOUT samples -> decay request
//   adaptation_condition   : cand_valid | decay_evt  (used in update_en)
//==============================================================================
module rpeak_detector_ref #(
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
    input  wire signed [DATA_W+1:0]     th,

    output wire                         r_peak,        // accepted R-peak pulse
    output wire                         cand_valid,
    output wire signed [DATA_W-1:0]     cand_amp,
    output wire                         decay_evt,
    output wire                         adaptation_condition
);
    // 3-sample window: x_nm1 = x[n-1], x_n = x[n], sample_in = x[n+1]
    reg signed [DATA_W-1:0] x_nm1, x_n;
    reg [1:0]               fill;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x_nm1 <= {DATA_W{1'b0}};
            x_n   <= {DATA_W{1'b0}};
            fill  <= 2'd0;
        end else if (sample_valid) begin
            x_nm1 <= x_n;
            x_n   <= sample_in;
            if (fill != 2'd2) fill <= fill + 1'b1;
        end
    end

    wire local_max = (fill == 2'd2) && (x_nm1 < x_n) && (x_n >= sample_in);

    reg [15:0] refr_cnt;       // refractory down-counter
    reg [15:0] since_peak;     // samples since last accepted peak (saturates)
    reg [15:0] decay_cnt;

    wire refractory = (refr_cnt != 16'd0);

    wire signed [DATA_W+1:0] x_n_ext = {{2{x_n[DATA_W-1]}}, x_n};

    assign cand_valid = sample_valid & local_max & ~refractory;
    assign cand_amp   = x_n;
    assign r_peak     = ce & local_max & ~refractory & (x_n_ext > th);

    assign decay_evt  = ce & (since_peak >= RR_TIMEOUT) & (decay_cnt == DECAY_PERIOD-1);
    assign adaptation_condition = cand_valid | decay_evt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            refr_cnt   <= 16'd0;
            since_peak <= 16'd0;
            decay_cnt  <= 16'd0;
        end else begin
            // Refractory is physical time: it keeps counting on every valid
            // sample, even during poor signal (otherwise it would stay frozen
            // across a noise burst and swallow the first good beat afterwards).
            if (r_peak)                       refr_cnt <= REFRACTORY;
            else if (sample_valid && refractory) refr_cnt <= refr_cnt - 1'b1;

            // Missing-beat timer: counts only trustworthy samples (ce=1)
            if (ce) begin
                if (r_peak) begin
                    since_peak <= 16'd0;
                    decay_cnt  <= 16'd0;
                end else if (since_peak < RR_TIMEOUT) begin
                    since_peak <= since_peak + 1'b1;
                end else begin
                    decay_cnt <= (decay_cnt == DECAY_PERIOD-1) ? 16'd0 : decay_cnt + 1'b1;
                end
            end
        end
    end
endmodule
