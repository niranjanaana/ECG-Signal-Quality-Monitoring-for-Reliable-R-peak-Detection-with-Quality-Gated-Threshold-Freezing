//==============================================================================
// rr_interval_counter_ref.v  -  R-R interval measurement between ACCEPTED peaks
//------------------------------------------------------------------------------
// Counts valid samples between two accepted R-peaks.  Any poor-signal sample
// (invalidate=1) discards the running interval, so no R-R interval that spans
// or touches a poor-signal period is ever reported.  An interval longer than
// MAX_RR samples is also discarded.
//==============================================================================
module rr_interval_counter_ref #(
    parameter CNT_W  = 16,
    parameter MAX_RR = 750          // 3 s @ 250 Hz  (=> 20 BPM minimum)
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire              ce,          // sample_valid & sqi_good
    input  wire              invalidate,  // sample_valid & ~sqi_good
    input  wire              r_peak,

    output reg  [CNT_W-1:0]  rr_samples,
    output reg               rr_valid     // 1-clk pulse: rr_samples is a valid interval
);
    reg              have_prev;
    reg [CNT_W-1:0]  cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            have_prev  <= 1'b0;
            cnt        <= {CNT_W{1'b0}};
            rr_samples <= {CNT_W{1'b0}};
            rr_valid   <= 1'b0;
        end else begin
            rr_valid <= 1'b0;
            if (invalidate) begin
                have_prev <= 1'b0;
                cnt       <= {CNT_W{1'b0}};
            end else if (ce) begin
                if (r_peak) begin
                    if (have_prev) begin
                        rr_samples <= cnt + 1'b1;
                        rr_valid   <= 1'b1;
                    end
                    have_prev <= 1'b1;
                    cnt       <= {CNT_W{1'b0}};
                end else if (have_prev) begin
                    if (cnt >= MAX_RR) have_prev <= 1'b0;   // interval too long
                    else               cnt       <= cnt + 1'b1;
                end
            end
        end
    end
endmodule
