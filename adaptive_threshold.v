//==============================================================================
// adaptive_threshold.v  -  Adaptive threshold registers with freeze (update_en)
//------------------------------------------------------------------------------
// Pan-Tompkins-style running estimates:
//   SPKI : running signal-peak level  (updated by accepted R-peak candidates)
//   NPKI : running noise-peak level   (updated by rejected candidates)
//   TH   = NPKI + (SPKI - NPKI) >> TH_SHIFT       (clamped to >= TH_MIN)
//
// A missing-beat decay lowers both levels when no beat has been found for
// RR_TIMEOUT samples (generated in rpeak_detector as decay_evt).
//
// THRESHOLD FREEZE: SPKI and NPKI change ONLY when update_en = 1.
//   update_en = sample_valid & sqi_good & adaptation_condition   (see top)
// When update_en = 0 the registers simply hold their previous value.
//
// AREA NOTES (behaviour is bit-identical to the previous version):
//  * SPKI / NPKI are convex averages of 12-bit samples (and of 0 / the INIT
//    values) so they never leave the DATA_W signed range -> DATA_W-bit
//    registers instead of DATA_W+2.   SPKI_INIT / NPKI_INIT / TH_MIN must fit
//    in DATA_W signed bits.
//  * TH is a pure function of (SPKI, NPKI): TH = clamp(f(SPKI,NPKI)).  The old
//    design stored it in a third register that always held exactly that value,
//    so the register (and the second TH adder chain after the update) is gone.
//    Because SPKI/NPKI freeze, TH freezes with them.
//  * For TH_SHIFT = 1:  NPKI + ((SPKI-NPKI)>>>1) == (SPKI+NPKI)>>>1  (one adder).
//  * The update (+) and the decay (-) share one add/sub unit per register.
//==============================================================================
module adaptive_threshold #(
    parameter DATA_W      = 12,
    parameter TH_SHIFT    = 1,     // TH = NPKI + (SPKI-NPKI)/2
    parameter SPK_SHIFT   = 3,     // SPKI += (peak - SPKI)/8
    parameter NPK_SHIFT   = 3,     // NPKI += (peak - NPKI)/8
    parameter DECAY_SHIFT = 3,     // level -= level/8 on a decay event
    parameter SPKI_INIT   = 600,
    parameter NPKI_INIT   = 0,
    parameter TH_MIN      = 150    // floor so TH never collapses into noise
)(
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         update_en,    // 0 = freeze
    input  wire                         cand_valid,   // a local-maximum candidate exists
    input  wire signed [DATA_W-1:0]     cand_amp,     // candidate amplitude x[n]
    input  wire                         decay_evt,    // missing-beat decay request
    output wire signed [DATA_W-1:0]     th             // current threshold
);
    localparam LW = DATA_W;        // level register width
    localparam DW = DATA_W + 1;    // difference / sum width

    reg  signed [LW-1:0] spki, npki;

    wire signed [DW-1:0] amp_d  = {cand_amp[DATA_W-1], cand_amp};
    wire signed [DW-1:0] spki_d = {spki[LW-1], spki};
    wire signed [DW-1:0] npki_d = {npki[LW-1], npki};

    //-------------------------------------------------------------------------
    // Threshold: combinational function of the two (freezable) levels
    //-------------------------------------------------------------------------
    reg  signed [DW-1:0] th_calc;
    always @* begin
        if (TH_SHIFT == 1) th_calc = (spki_d + npki_d) >>> 1;
        else               th_calc = npki_d + ((spki_d - npki_d) >>> TH_SHIFT);
    end
    wire signed [DW-1:0] th_w = (th_calc < TH_MIN) ? TH_MIN : th_calc;
    assign th = th_w[LW-1:0];

    wire is_sig = (cand_amp > th);

    //-------------------------------------------------------------------------
    // Level updates: one add/sub unit per register
    //   update : R + ((amp - R) >>> SHIFT)
    //   decay  : R - (R >>> DECAY_SHIFT)
    //-------------------------------------------------------------------------
    wire s_upd = cand_valid &  is_sig;
    wire n_upd = cand_valid & ~is_sig;
    wire dec   = ~cand_valid & decay_evt;

    wire signed [DW-1:0] s_step = s_upd ? ((amp_d - spki_d) >>> SPK_SHIFT)
                                        : (spki_d >>> DECAY_SHIFT);
    wire signed [DW-1:0] n_step = n_upd ? ((amp_d - npki_d) >>> NPK_SHIFT)
                                        : (npki_d >>> DECAY_SHIFT);
    // one add/sub per register:  R + X  or  R - X = R + ~X + 1   (carry-in trick)
    wire [DW:0] s_sum = {spki_d, 1'b1} + {(s_upd ? s_step : ~s_step), ~s_upd};
    wire [DW:0] n_sum = {npki_d, 1'b1} + {(n_upd ? n_step : ~n_step), ~n_upd};
    wire signed [DW-1:0] s_new = s_sum[DW:1];
    wire signed [DW-1:0] n_new = n_sum[DW:1];

    localparam signed [LW-1:0] SPKI_I = SPKI_INIT;
    localparam signed [LW-1:0] NPKI_I = NPKI_INIT;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            spki <= SPKI_I;
            npki <= NPKI_I;
        end else if (update_en) begin        // else: levels (and TH) HOLD (freeze)
            if (s_upd | dec) spki <= s_new[LW-1:0];
            if (n_upd | dec) npki <= n_new[LW-1:0];
        end
    end
endmodule
