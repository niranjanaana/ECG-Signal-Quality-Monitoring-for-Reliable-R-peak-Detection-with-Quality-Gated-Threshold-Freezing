`timescale 1ns/1ps
// Cycle-accurate differential test: original (ref) vs optimized (dut), same inputs.
module tb_diff #(
    parameter SQI = 1, parameter FS = 250, parameter TH_SHIFT = 1,
    parameter REFR = 50, parameter RRTO = 375, parameter DECP = 64,
    parameter W = 16, parameter NOISE_TH = 8000, parameter N_CLEAN = 2,
    parameter FLAT_LEN = 64, parameter SAT_LIMIT = 3, parameter FLAT_TH = 2,
    parameter MAX_RR = 750, parameter BPM_MIN = 30, parameter BPM_MAX = 240,
    parameter TH_MIN = 150, parameter SPKI_INIT = 600, parameter NPKI_INIT = 0
);
    localparam DW = 12;
    reg clk = 0, rst_n = 0;
    reg signed [DW-1:0] sample_in = 0;
    reg sample_valid = 0;
    always #5 clk = ~clk;

    wire        a_sg, a_bad, a_fl, a_sa, a_no, a_rp, a_bv, a_bu;  wire [9:0] a_bpm; wire signed [DW+1:0] a_th;
    wire        b_sg, b_bad, b_fl, b_sa, b_no, b_rp, b_bv, b_bu;  wire [9:0] b_bpm; wire signed [DW+1:0] b_th;

    `define PARAMS .SQI_ENABLE(SQI), .DATA_W(DW), .FS(FS), .TH_SHIFT(TH_SHIFT), .REFRACTORY(REFR), \
        .RR_TIMEOUT(RRTO), .DECAY_PERIOD(DECP), .W(W), .NOISE_TH(NOISE_TH), .N_CLEAN(N_CLEAN), \
        .FLAT_LEN(FLAT_LEN), .SAT_LIMIT(SAT_LIMIT), .FLAT_TH(FLAT_TH), .MAX_RR(MAX_RR), \
        .BPM_MIN(BPM_MIN), .BPM_MAX(BPM_MAX), .TH_MIN(TH_MIN), .SPKI_INIT(SPKI_INIT), .NPKI_INIT(NPKI_INIT)

    ecg_sqi_top_ref #(`PARAMS) ref_i (.clk(clk), .rst_n(rst_n), .sample_in(sample_in), .sample_valid(sample_valid),
        .sqi_good(a_sg), .bad_signal(a_bad), .flat_flag(a_fl), .sat_flag(a_sa), .noise_flag(a_no),
        .r_peak(a_rp), .bpm(a_bpm), .bpm_valid(a_bv), .bpm_update(a_bu), .th_dbg(a_th));
    ecg_sqi_top     #(`PARAMS) dut_i (.clk(clk), .rst_n(rst_n), .sample_in(sample_in), .sample_valid(sample_valid),
        .sqi_good(b_sg), .bad_signal(b_bad), .flat_flag(b_fl), .sat_flag(b_sa), .noise_flag(b_no),
        .r_peak(b_rp), .bpm(b_bpm), .bpm_valid(b_bv), .bpm_update(b_bu), .th_dbg(b_th));

    integer MODE, SEED, NS, AMP, MINSP, MAXSP, RSTS, RRMODE;
    integer s, p, v, k, gap, beat_left, beat_pos, rr, phase, ph_left, walk;
    integer errors, cyc, n_rp, n_bu, n_bad, n_bv, th_min_seen, th_max_seen;

    function integer absi(input integer a); absi = (a < 0) ? -a : a; endfunction
    function integer shape(input integer q);
        integer t;
        begin
            t = 0;
            if (q >= 30 && q <= 38) begin t = 100 - 25*absi(q-34); if (t < 0) t = 0; end
            else if (q == 57) t = -50;  else if (q == 58) t = 200;  else if (q == 59) t = 600;
            else if (q == 60) t = 1000; else if (q == 61) t = 450;  else if (q == 62) t = -150;
            else if (q == 63) t = -50;
            else if (q >= 95 && q <= 115) begin t = 200 - 20*absi(q-105); if (t < 0) t = 0; end
            shape = (t * AMP) / 100;
        end
    endfunction
    function integer rnd(input integer lo, input integer hi);   // inclusive
        integer r;
        begin r = $random(SEED); if (r < 0) r = -r; rnd = lo + (r % (hi - lo + 1)); end
    endfunction

    // compare every cycle (sample just before the rising edge)
    always @(negedge clk) if (rst_n !== 1'bx) begin
        cyc = cyc + 1;
        if ({a_sg,a_bad,a_fl,a_sa,a_no,a_rp,a_bv,a_bu,a_bpm,a_th} !== {b_sg,b_bad,b_fl,b_sa,b_no,b_rp,b_bv,b_bu,b_bpm,b_th}) begin
            errors = errors + 1;
            if (errors <= 5)
                $display("MISMATCH cyc %0d: ref sg%b fl%b sa%b no%b rp%b bv%b bu%b bpm%0d th%0d | dut sg%b fl%b sa%b no%b rp%b bv%b bu%b bpm%0d th%0d",
                    cyc, a_sg,a_fl,a_sa,a_no,a_rp,a_bv,a_bu,a_bpm,a_th, b_sg,b_fl,b_sa,b_no,b_rp,b_bv,b_bu,b_bpm,b_th);
        end
        if (a_rp) n_rp = n_rp + 1;
        if (a_bu) n_bu = n_bu + 1;
        if (!a_sg) n_bad = n_bad + 1;
        if (a_bv) n_bv = n_bv + 1;
        if (a_th < th_min_seen) th_min_seen = a_th;
        if (a_th > th_max_seen) th_max_seen = a_th;
    end

    initial begin
        errors = 0; cyc = 0; n_rp = 0; n_bu = 0; n_bad = 0; n_bv = 0; th_min_seen = 99999; th_max_seen = -99999;
        if (!$value$plusargs("MODE=%d", MODE))   MODE = 0;
        if (!$value$plusargs("SEED=%d", SEED))   SEED = 1;
        if (!$value$plusargs("NS=%d", NS))       NS = 30000;
        if (!$value$plusargs("AMP=%d", AMP))     AMP = 100;
        if (!$value$plusargs("MINSP=%d", MINSP)) MINSP = 2;
        if (!$value$plusargs("MAXSP=%d", MAXSP)) MAXSP = 12;
        if (!$value$plusargs("RSTS=%d", RSTS))   RSTS = 0;
        if (!$value$plusargs("RRMODE=%d", RRMODE)) RRMODE = 0;
        beat_left = 0; beat_pos = 0; phase = 0; ph_left = 1500; walk = 0; rr = 200;
        repeat (4) @(negedge clk);
        rst_n = 1;
        for (s = 0; s < NS; s = s + 1) begin
            // phase machine for MODE 0 / 2 : 0 clean, 1 noise, 2 flat, 3 sat
            if (ph_left <= 0) begin
                phase = (rnd(0,9) < 5) ? 0 : rnd(0,3);
                ph_left = rnd(30, 900);
                if (rnd(0,3) == 0) AMP = rnd(15, 160);
            end
            ph_left = ph_left - 1;
            // beat scheduler (random R-R: includes <60 and >500 sample intervals)
            if (beat_left <= 0) begin
                rr = (RRMODE == 1) ? rnd(50, 75) : (RRMODE == 2) ? rnd(480, 520) : ((rnd(0,9) < 7) ? rnd(120, 320) : rnd(30, 700));
                beat_left = rr; beat_pos = 0;
            end
            beat_left = beat_left - 1; beat_pos = beat_pos + 1;

            case (MODE)
                0: begin   // synthetic ECG + noise/flat/sat phases
                    case (phase)
                        0: v = shape(beat_pos) + rnd(-3, 3);
                        1: v = rnd(-2048, 2047);
                        2: v = rnd(-1, 1);
                        default: v = (rnd(0,7) == 0) ? 2046 : 2047;
                    endcase
                end
                1: v = rnd(-2048, 2047);               // pure random, full range
                default: begin                          // random walk + jumps + rails
                    walk = walk + rnd(-120, 120);
                    if (rnd(0, 40) == 0) walk = rnd(-2048, 2047);
                    if (rnd(0, 60) == 0) walk = (rnd(0,1) ? 2047 : -2048);
                    if (walk > 2047) walk = 2047;
                    if (walk < -2048) walk = -2048;
                    v = (phase == 0) ? (walk / 2 + shape(beat_pos)) : walk;
                end
            endcase
            if (v > 2047) v = 2047;
            if (v < -2048) v = -2048;

            if (RSTS != 0 && rnd(0, 4000) == 0) begin    // mid-run async reset
                #3 rst_n = 0; #4 rst_n = 1;
            end

            gap = rnd(MINSP, MAXSP);
            @(negedge clk);
            sample_in = v[DW-1:0]; sample_valid = 1;
            @(negedge clk);
            sample_valid = 0;
            for (k = 2; k < gap; k = k + 1) begin
                sample_in = rnd(-2048, 2047);           // garbage while invalid
                @(negedge clk);
            end
        end
        repeat (40) @(negedge clk);
        $display("RESULT mode=%0d seed=%0d SQI=%0d : %0d cycles, mismatches=%0d | rpeaks=%0d bpm_updates=%0d bad_cycles=%0d bpm_valid_cycles=%0d th_range=[%0d..%0d]",
                 MODE, SEED, SQI, cyc, errors, n_rp, n_bu, n_bad, n_bv, th_min_seen, th_max_seen);
        if (errors == 0) $display("EQUIVALENT"); else $display("DIFFERENT");
        $finish;
    end
endmodule
