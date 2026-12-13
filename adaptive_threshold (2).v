//==============================================================================
// adaptive_threshold_ref.v  -  Adaptive threshold registers with freeze (update_en)
//------------------------------------------------------------------------------
// Pan-Tompkins-style running estimates:
//   SPKI : running signal-peak level  (updated by accepted R-peak candidates)
//   NPKI : running noise-peak level   (updated by rejected candidates)
//   TH   = NPKI + (SPKI - NPKI) >> TH_SHIFT
//
// A missing-beat decay lowers both levels when no beat has been found for
// RR_TIMEOUT samples (generated in rpeak_detector_ref as decay_evt), so a wrongly
// high threshold can eventually recover even without the freeze feature.
//
// THRESHOLD FREEZE: all three registers change ONLY when update_en = 1.
//   update_en = sample_valid & sqi_good & adaptation_condition   (see top)
// When update_en = 0 the registers simply hold their previous value.
//==============================================================================
module adaptive_threshold_ref #(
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
    output wire signed [DATA_W+1:0]     th             // current threshold
);
    localparam AW = DATA_W + 2;

    reg  signed [AW-1:0] spki, npki, th_r;
    assign th = th_r;

    wire signed [AW-1:0] amp_x  = {{2{cand_amp[DATA_W-1]}}, cand_amp};
    wire                 is_sig = (amp_x > th_r);

    reg  signed [AW-1:0] spki_n, npki_n, th_calc, th_n;

    always @* begin
        spki_n = spki;
        npki_n = npki;
        if (cand_valid) begin
            if (is_sig) spki_n = spki + ((amp_x - spki) >>> SPK_SHIFT);
            else        npki_n = npki + ((amp_x - npki) >>> NPK_SHIFT);
        end else if (decay_evt) begin
            spki_n = spki - (spki >>> DECAY_SHIFT);
            npki_n = npki - (npki >>> DECAY_SHIFT);
        end
        th_calc = npki_n + ((spki_n - npki_n) >>> TH_SHIFT);
        th_n    = (th_calc < TH_MIN) ? TH_MIN : th_calc;
    end

    localparam signed [AW-1:0] SPKI_I = SPKI_INIT;
    localparam signed [AW-1:0] NPKI_I = NPKI_INIT;
    localparam signed [AW-1:0] TH_I0  = NPKI_I + ((SPKI_I - NPKI_I) >>> TH_SHIFT);
    localparam signed [AW-1:0] TH_I   = (TH_I0 < TH_MIN) ? TH_MIN : TH_I0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            spki <= SPKI_I;
            npki <= NPKI_I;
            th_r <= TH_I;
        end else if (update_en) begin        // else: threshold HOLDS (freeze)
            spki <= spki_n;
            npki <= npki_n;
            th_r <= th_n;
        end
    end
endmodule
