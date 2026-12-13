//==============================================================================
// ecg_sqi_top.v  -  Hardware-efficient ECG signal-quality monitoring with
//                   Threshold Freeze for reliable R-peak detection
//------------------------------------------------------------------------------
//  ECG in -> SQI (flat-line / saturation / noise / recovery)
//                |  sqi_good
//                v
//     ce          = sample_valid & sqi_good
//     update_en   = sample_valid & sqi_good & adaptation_condition
//                |
//   R-peak detector -> R-R interval counter -> BPM calculator
//          ^
//   adaptive-threshold registers (HOLD their value when update_en = 0)
//
// SQI_ENABLE = 1 : proposed design (SQI + threshold freeze + peak suppression
//                  + R-R invalidation).
// SQI_ENABLE = 0 : baseline detector with NO SQI (same detector, same
//                  threshold algorithm, nothing frozen) - use this build as
//                  the reference for freeze-on vs freeze-off and for the
//                  area / timing / power comparison in Yosys + OpenROAD.
//
// clk / rst_n (active-low, asynchronous assert) are common to all blocks.
// flat_flag is a POSSIBLE lead-off indication only; no dedicated lead-off
// input is assumed.
//
// AREA NOTE: external ports are unchanged.  Internally the R-R interval is
// RR_W = clog2(MAX_RR+2) bits (was 16) and the threshold is DATA_W bits
// (sign-extended to DATA_W+2 only for the th_dbg port).
//==============================================================================
module ecg_sqi_top #(
    parameter SQI_ENABLE   = 1,
    parameter DATA_W       = 12,
    parameter FS           = 250,
    // SQI parameters
    parameter FLAT_TH      = 2,
    parameter FLAT_LEN     = 64,
    parameter SAT_LIMIT    = 3,
    parameter W            = 16,
    parameter NOISE_TH     = 8000,
    parameter N_CLEAN      = 2,
    // detector / threshold parameters
    parameter REFRACTORY   = 50,
    parameter RR_TIMEOUT   = 375,
    parameter DECAY_PERIOD = 64,
    parameter TH_SHIFT     = 1,
    parameter SPKI_INIT    = 600,
    parameter NPKI_INIT    = 0,
    parameter TH_MIN       = 150,
    // BPM parameters
    parameter BPM_W        = 10,
    parameter BPM_MIN      = 30,
    parameter BPM_MAX      = 240,
    parameter MAX_RR       = 750
)(
    input  wire                        clk,
    input  wire                        rst_n,
    input  wire signed [DATA_W-1:0]    sample_in,
    input  wire                        sample_valid,

    // signal-quality status
    output wire                        sqi_good,
    output wire                        bad_signal,
    output wire                        flat_flag,    // possible lead-off indication
    output wire                        sat_flag,
    output wire                        noise_flag,

    // detection results
    output wire                        r_peak,       // accepted R-peak pulse
    output wire [BPM_W-1:0]            bpm,
    output wire                        bpm_valid,
    output wire                        bpm_update,

    // debug
    output wire signed [DATA_W+1:0]    th_dbg
);
    localparam RR_W = $clog2(MAX_RR + 2);   // R-R interval counter / register width

    //-------------------------------------------------------------------------
    // SQI (always monitoring every valid sample, also during poor signal)
    //-------------------------------------------------------------------------
    wire sqi_good_i, flat_i, sat_i, noise_i;

    generate
        if (SQI_ENABLE != 0) begin : g_sqi
            sqi_monitor #(
                .DATA_W(DATA_W), .FLAT_TH(FLAT_TH), .FLAT_LEN(FLAT_LEN),
                .SAT_LIMIT(SAT_LIMIT), .W(W), .NOISE_TH(NOISE_TH),
                .N_CLEAN(N_CLEAN), .INIT_GOOD(0)
            ) u_sqi (
                .clk(clk), .rst_n(rst_n),
                .sample_valid(sample_valid), .sample_in(sample_in),
                .sqi_good(sqi_good_i), .bad_signal(),
                .flat_flag(flat_i), .sat_flag(sat_i), .noise_flag(noise_i)
            );
        end else begin : g_nosqi
            assign sqi_good_i = 1'b1;
            assign flat_i     = 1'b0;
            assign sat_i      = 1'b0;
            assign noise_i    = 1'b0;
        end
    endgenerate

    assign sqi_good   = sqi_good_i;
    assign bad_signal = ~sqi_good_i;
    assign flat_flag  = flat_i;
    assign sat_flag   = sat_i;
    assign noise_flag = noise_i;

    //-------------------------------------------------------------------------
    // Enables
    //-------------------------------------------------------------------------
    wire adaptation_condition;
    wire ce         = sample_valid & sqi_good_i;                          // downstream clock-enable
    wire update_en  = sample_valid & sqi_good_i & adaptation_condition;   // threshold update enable
    wire invalidate = sample_valid & ~sqi_good_i;                         // poor-signal sample

    //-------------------------------------------------------------------------
    // R-peak detector + adaptive threshold registers
    //-------------------------------------------------------------------------
    wire signed [DATA_W-1:0] th;
    wire                     cand_valid, decay_evt;
    wire signed [DATA_W-1:0] cand_amp;

    rpeak_detector #(
        .DATA_W(DATA_W), .REFRACTORY(REFRACTORY),
        .RR_TIMEOUT(RR_TIMEOUT), .DECAY_PERIOD(DECAY_PERIOD)
    ) u_det (
        .clk(clk), .rst_n(rst_n),
        .sample_valid(sample_valid), .ce(ce),
        .sample_in(sample_in), .th(th),
        .r_peak(r_peak), .cand_valid(cand_valid), .cand_amp(cand_amp),
        .decay_evt(decay_evt), .adaptation_condition(adaptation_condition)
    );

    adaptive_threshold #(
        .DATA_W(DATA_W), .TH_SHIFT(TH_SHIFT),
        .SPKI_INIT(SPKI_INIT), .NPKI_INIT(NPKI_INIT), .TH_MIN(TH_MIN)
    ) u_th (
        .clk(clk), .rst_n(rst_n),
        .update_en(update_en),
        .cand_valid(cand_valid), .cand_amp(cand_amp), .decay_evt(decay_evt),
        .th(th)
    );

    assign th_dbg = {{2{th[DATA_W-1]}}, th};

    //-------------------------------------------------------------------------
    // R-R interval and BPM (only from valid intervals between accepted peaks)
    //-------------------------------------------------------------------------
    wire [RR_W-1:0] rr_samples;
    wire            rr_valid;

    rr_interval_counter #(.CNT_W(RR_W), .MAX_RR(MAX_RR)) u_rr (
        .clk(clk), .rst_n(rst_n),
        .ce(ce), .invalidate(invalidate), .r_peak(r_peak),
        .rr_samples(rr_samples), .rr_valid(rr_valid)
    );

    bpm_calculator #(
        .FS(FS), .RR_W(RR_W), .BPM_W(BPM_W), .BPM_MIN(BPM_MIN), .BPM_MAX(BPM_MAX)
    ) u_bpm (
        .clk(clk), .rst_n(rst_n),
        .rr_valid(rr_valid), .rr_samples(rr_samples), .invalidate(invalidate),
        .bpm(bpm), .bpm_valid(bpm_valid), .bpm_update(bpm_update)
    );
endmodule
