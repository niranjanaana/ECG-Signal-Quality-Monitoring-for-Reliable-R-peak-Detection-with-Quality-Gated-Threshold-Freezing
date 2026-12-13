//==============================================================================
// bpm_calculator_ref.v  -  BPM = 60 * fs / (samples between accepted R-peaks)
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
//==============================================================================
module bpm_calculator_ref #(
    parameter FS      = 250,      // sampling frequency in Hz
    parameter RR_W    = 16,
    parameter BPM_W   = 10,
    parameter BPM_MIN = 30,
    parameter BPM_MAX = 240
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire              rr_valid,
    input  wire [RR_W-1:0]   rr_samples,
    input  wire              invalidate,

    output reg  [BPM_W-1:0]  bpm,
    output reg               bpm_valid,
    output reg               bpm_update
);
    localparam NUM   = 60 * FS;
    localparam NUM_W = $clog2(NUM + 1);
    localparam CW    = $clog2(NUM_W + 1) + 1;

    reg                 busy;
    reg [CW-1:0]        i;
    reg [NUM_W-1:0]     num_sh, quo;
    reg [RR_W-1:0]      den;
    reg [RR_W:0]        rem;

    wire [RR_W:0]       rem_sh = {rem[RR_W-1:0], num_sh[NUM_W-1]};
    wire                ge     = (rem_sh >= {1'b0, den});
    wire [NUM_W-1:0]    quo_n  = {quo[NUM_W-2:0], ge};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy       <= 1'b0;
            i          <= {CW{1'b0}};
            num_sh     <= {NUM_W{1'b0}};
            quo        <= {NUM_W{1'b0}};
            den        <= {RR_W{1'b0}};
            rem        <= {(RR_W+1){1'b0}};
            bpm        <= {BPM_W{1'b0}};
            bpm_valid  <= 1'b0;
            bpm_update <= 1'b0;
        end else begin
            bpm_update <= 1'b0;
            if (invalidate) bpm_valid <= 1'b0;

            if (!busy) begin
                if (rr_valid && rr_samples != 0) begin
                    busy   <= 1'b1;
                    i      <= NUM_W;
                    num_sh <= NUM;
                    quo    <= {NUM_W{1'b0}};
                    rem    <= {(RR_W+1){1'b0}};
                    den    <= rr_samples;
                end
            end else begin
                rem    <= ge ? (rem_sh - {1'b0, den}) : rem_sh;
                quo    <= quo_n;
                num_sh <= {num_sh[NUM_W-2:0], 1'b0};
                i      <= i - 1'b1;
                if (i == 1) begin
                    busy <= 1'b0;
                    if (quo_n >= BPM_MIN && quo_n <= BPM_MAX) begin
                        bpm        <= quo_n[BPM_W-1:0];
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
