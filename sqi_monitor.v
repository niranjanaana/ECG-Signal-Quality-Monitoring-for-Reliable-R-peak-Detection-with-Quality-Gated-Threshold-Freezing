//==============================================================================
// sqi_monitor.v  -  Lightweight ECG Signal Quality Index (SQI)
//------------------------------------------------------------------------------
// Three cheap checks run on EVERY valid sample (the SQI never stops monitoring,
// even while the signal is poor, so the system can recover):
//   1. Flat-line  : |x[n]-x[n-1]| < FLAT_TH for FLAT_LEN consecutive samples
//                   (POSSIBLE lead-off only - cannot confirm electrode loss)
//   2. Saturation : sample == MAX or MIN code for more than SAT_LIMIT samples
//   3. Noise      : sum of |x[n]-x[n-1]| over a block of W samples > NOISE_TH
//
// Decision / recovery:
//   * flat or saturation flags drop sqi_good immediately.
//   * the noise flag is evaluated once per W-sample window (block window,
//     one accumulator - cheaper than a sliding window; detection latency is
//     therefore up to W samples).
//   * sqi_good returns to 1 only after N_CLEAN consecutive CLEAN windows.
//
// All of FLAT_TH, FLAT_LEN, SAT_LIMIT, W, NOISE_TH, N_CLEAN need tuning for the
// real ADC resolution / sampling rate / front end.
//
// AREA NOTES (behaviour identical to the previous version):
//  * Every counter is sized from the parameter it counts to (was a fixed 16 bit).
//  * |dx| of two DATA_W-bit samples always fits DATA_W bits (max 2^DATA_W - 1),
//    and the W-sample sum fits DATA_W + clog2(W) bits.
//==============================================================================
module sqi_monitor #(
    parameter DATA_W    = 12,     // signed ADC sample width
    parameter FLAT_TH   = 2,      // |dx| below this counts as "flat"
    parameter FLAT_LEN  = 64,     // consecutive flat samples -> flat flag
    parameter SAT_LIMIT = 3,      // consecutive MAX/MIN samples allowed
    parameter W         = 16,     // noise window length (samples)
    parameter NOISE_TH  = 8000,   // window sum of |dx| above this -> noisy
    parameter N_CLEAN   = 2,      // clean windows needed for recovery
    parameter INIT_GOOD = 0       // sqi_good value after reset
)(
    input  wire                      clk,
    input  wire                      rst_n,
    input  wire                      sample_valid,
    input  wire signed [DATA_W-1:0]  sample_in,

    output reg                       sqi_good,
    output wire                      bad_signal,
    output reg                       flat_flag,   // possible lead-off indication
    output reg                       sat_flag,
    output reg                       noise_flag
);
    //-------------------------------------------------------------------------
    localparam signed [DATA_W-1:0] MAXV = {1'b0, {(DATA_W-1){1'b1}}};
    localparam signed [DATA_W-1:0] MINV = {1'b1, {(DATA_W-1){1'b0}}};

    localparam FW  = (FLAT_LEN  > 0) ? $clog2(FLAT_LEN + 1)  : 1;   // flat_cnt   0..FLAT_LEN
    localparam SAW = $clog2(SAT_LIMIT + 2);                         // sat_cnt    0..SAT_LIMIT+1
    localparam CLW = (N_CLEAN   > 0) ? $clog2(N_CLEAN + 1)  : 1;    // clean_cnt  0..N_CLEAN
    localparam WW  = (W > 1) ? $clog2(W) : 1;                       // window counter width
    localparam SW  = DATA_W + WW;                                   // noise-sum width

    assign bad_signal = ~sqi_good;

    //-------------------------------------------------------------------------
    // |x[n] - x[n-1]|
    //-------------------------------------------------------------------------
    reg  signed [DATA_W-1:0] x_prev;
    reg                      have_prev;

    wire signed [DATA_W:0] diff =
        $signed({sample_in[DATA_W-1], sample_in}) - $signed({x_prev[DATA_W-1], x_prev});
    // |dx| = (dx ^ sign) + sign : the "+ sign" is folded into the accumulator's
    // carry-in below, so no separate negate/increment chain is needed.
    wire             sgn     = diff[DATA_W];
    wire [DATA_W-1:0] mag1c  = diff[DATA_W-1:0] ^ {DATA_W{sgn}};

    //-------------------------------------------------------------------------
    // Flat-line and saturation counters (next-state computed combinationally)
    //-------------------------------------------------------------------------
    reg [FW-1:0]  flat_cnt;
    reg [SAW-1:0] sat_cnt;

    wire is_flat_step = have_prev && (diff > -FLAT_TH) && (diff < FLAT_TH);   // |dx| < FLAT_TH
    wire is_sat_samp  = (sample_in == MAXV) || (sample_in == MINV);

    wire [FW-1:0]  flat_cnt_n = !is_flat_step          ? {FW{1'b0}}  :
                                (flat_cnt >= FLAT_LEN) ? flat_cnt    : flat_cnt + 1'b1;
    wire [SAW-1:0] sat_cnt_n  = !is_sat_samp           ? {SAW{1'b0}} :
                                (sat_cnt > SAT_LIMIT)  ? sat_cnt     : sat_cnt + 1'b1;

    wire flat_now = (flat_cnt_n >= FLAT_LEN);
    wire sat_now  = (sat_cnt_n  >  SAT_LIMIT);

    //-------------------------------------------------------------------------
    // Noise: block window accumulator of |dx|
    //-------------------------------------------------------------------------
    reg [WW-1:0] win_cnt;
    reg [SW-1:0] noise_sum;
    reg          flat_hit_win, sat_hit_win;      // flags seen inside this window

    wire win_end = (win_cnt == W-1);
    wire [SW:0]   sum_x = {noise_sum, 1'b1} + {{(SW-DATA_W){1'b0}}, (have_prev ? mag1c : {DATA_W{1'b0}}),
                                               (have_prev & sgn)};
    wire [SW-1:0] sum_n = sum_x[SW:1];
    wire noise_bad_win = (sum_n > NOISE_TH);

    wire flat_hit_n = flat_hit_win | flat_now;
    wire sat_hit_n  = sat_hit_win  | sat_now;

    //-------------------------------------------------------------------------
    // Sequential logic - runs only on valid samples
    //-------------------------------------------------------------------------
    reg [CLW-1:0] clean_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x_prev       <= {DATA_W{1'b0}};
            have_prev    <= 1'b0;
            flat_cnt     <= {FW{1'b0}};
            sat_cnt      <= {SAW{1'b0}};
            win_cnt      <= {WW{1'b0}};
            noise_sum    <= {SW{1'b0}};
            flat_hit_win <= 1'b0;
            sat_hit_win  <= 1'b0;
            clean_cnt    <= {CLW{1'b0}};
            sqi_good     <= (INIT_GOOD != 0);
            flat_flag    <= 1'b0;
            sat_flag     <= 1'b0;
            noise_flag   <= 1'b0;
        end else if (sample_valid) begin
            x_prev    <= sample_in;
            have_prev <= 1'b1;
            flat_cnt  <= flat_cnt_n;
            sat_cnt   <= sat_cnt_n;
            flat_flag <= flat_now;
            sat_flag  <= sat_now;

            // fast reaction: flat-line / saturation drop sqi_good at once
            if (flat_now || sat_now) begin
                sqi_good  <= 1'b0;
                clean_cnt <= {CLW{1'b0}};
            end

            if (win_end) begin
                win_cnt      <= {WW{1'b0}};
                noise_sum    <= {SW{1'b0}};
                flat_hit_win <= 1'b0;
                sat_hit_win  <= 1'b0;
                noise_flag   <= noise_bad_win;

                if (noise_bad_win || flat_hit_n || sat_hit_n) begin
                    sqi_good  <= 1'b0;
                    clean_cnt <= {CLW{1'b0}};
                end else begin
                    if (clean_cnt < N_CLEAN)
                        clean_cnt <= clean_cnt + 1'b1;
                    if (clean_cnt + 1 >= N_CLEAN)
                        sqi_good <= 1'b1;
                end
            end else begin
                win_cnt      <= win_cnt + 1'b1;
                noise_sum    <= sum_n;
                flat_hit_win <= flat_hit_n;
                sat_hit_win  <= sat_hit_n;
            end
        end
    end
endmodule
