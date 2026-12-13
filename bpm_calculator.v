//==============================================================================
// bpm_calculator.v  -  BPM = 60 * fs / (samples between accepted R-peaks)
//------------------------------------------------------------------------------
// Sequential restoring divider (NUM_W cycles per result, no big combinational
// divider).  The divider runs on clk, not on the sample clock-enable, so a
// division that has started always finishes.
//
//   bpm_update : 1-clk pulse when a new BPM value is available
//   bpm_valid  : stays 1 while the last BPM is trustworthy; cleared on
//                'invalidate' (poor signal) or an implausible result
//
// A result is accepted only if BPM_MIN <= bpm <= BPM_MAX (plausibility check).
// An rr_valid arriving while busy is ignored (the refractory period guarantees
// beats are far apart compared with the NUM_W-cycle division time).
//
// AREA NOTES (behaviour identical to the previous version):
//  * The numerator 60*FS is a constant, so the old 14-bit numerator shift
//    register is replaced by a tiny constant lookup indexed by the cycle counter.
//  * The divisor is NOT copied into a private register: rr_samples (held by
//    rr_interval_counter) is stable for the whole division, because two
//    rr_valid pulses are >= REFRACTORY samples (>= REFRACTORY clk) apart and
//    REFRACTORY > NUM_W + 2.   KEEP THIS TRUE if you retune REFRACTORY or
//    FS, or drive rr_samples from a source that can change during a division.
//  * Only the low BW = clog2(BPM_MAX+1) quotient bits are stored; anything that
//    shifts out above them sets a sticky 'ovf' flag (quotient > BPM_MAX).
//  * RR_W, BPM_W and every counter are sized to what they hold.
//==============================================================================
module bpm_calculator #(
    parameter FS      = 250,      // sampling frequency in Hz
    parameter RR_W    = 16,
    parameter BPM_W   = 10,
    parameter BPM_MIN = 30,
    parameter BPM_MAX = 240
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire              rr_valid,
    input  wire [RR_W-1:0]   rr_samples,   // must stay stable while the divider is busy
    input  wire              invalidate,

    output wire [BPM_W-1:0]  bpm,
    output reg               bpm_valid,
    output reg               bpm_update
);
    localparam NUM   = 60 * FS;
    localparam NUM_W = $clog2(NUM + 1);
    localparam CW    = $clog2(NUM_W + 1);        // cycle counter 0..NUM_W
    localparam BW    = $clog2(BPM_MAX + 1);      // stored quotient bits
    localparam [NUM_W-1:0] NUM_BITS = NUM;

    reg                 busy;
    reg [CW-1:0]        i;
    reg [BW-1:0]        quo;
    reg                 ovf;                      // quotient already exceeds BW bits
    reg [RR_W:0]        rem;
    reg [BW-1:0]        bpm_r;

    assign bpm = bpm_r;                           // zero-extended / truncated to BPM_W

    // constant numerator bit for this cycle: NUM[i-1]  (i counts NUM_W .. 1)
    reg num_msb;
    integer k;
    always @* begin
        num_msb = 1'b0;
        for (k = 0; k < NUM_W; k = k + 1)
            if (i == k + 1) num_msb = NUM_BITS[k];
    end

    wire [RR_W:0]    rem_sh = {rem[RR_W-1:0], num_msb};
    // one subtractor gives both the compare (no borrow) and the new remainder
    wire [RR_W+1:0]  rem_df = {1'b0, rem_sh} - {2'b0, rr_samples};
    wire             ge     = ~rem_df[RR_W+1];
    wire [BW-1:0]    quo_n  = {quo[BW-2:0], ge};
    wire             ovf_n  = ovf | quo[BW-1];    // bits shifted out above BW

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy       <= 1'b0;
            i          <= {CW{1'b0}};
            quo        <= {BW{1'b0}};
            ovf        <= 1'b0;
            rem        <= {(RR_W+1){1'b0}};
            bpm_r      <= {BW{1'b0}};
            bpm_valid  <= 1'b0;
            bpm_update <= 1'b0;
        end else begin
            bpm_update <= 1'b0;
            if (invalidate) bpm_valid <= 1'b0;

            if (!busy) begin
                if (rr_valid && rr_samples != 0) begin
                    busy <= 1'b1;
                    i    <= NUM_W;
                    quo  <= {BW{1'b0}};
                    ovf  <= 1'b0;
                    rem  <= {(RR_W+1){1'b0}};
                end
            end else begin
                rem  <= ge ? rem_df[RR_W:0] : rem_sh;
                quo  <= quo_n;
                ovf  <= ovf_n;
                i    <= i - 1'b1;
                if (i == 1) begin
                    busy <= 1'b0;
                    if (!ovf_n && quo_n >= BPM_MIN && quo_n <= BPM_MAX) begin
                        bpm_r      <= quo_n;
                        bpm_valid  <= ~invalidate;
                        bpm_update <= 1'b1;
                    end else begin
                        bpm_valid  <= 1'b0;
                    end
                end
            end
        end
    end
endmodule
