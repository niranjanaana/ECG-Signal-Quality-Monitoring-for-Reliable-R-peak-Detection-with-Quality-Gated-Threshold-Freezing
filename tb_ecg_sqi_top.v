`timescale 1ns/1ps
//==============================================================================
// tb_ecg_sqi_top.v - Self-checking testbench (Icarus Verilog + GTKWave)
//------------------------------------------------------------------------------
// Two DUTs see the SAME synthetic ECG:
//   dut_frz : SQI_ENABLE=1  (proposed: SQI + threshold freeze)
//   dut_base: SQI_ENABLE=0  (baseline: same detector, nothing frozen)
//
// Stimulus (sample index, fs = 250 Hz, 75 BPM = 200 samples/beat):
//      0..1999  clean ECG
//   2000..2599  noise burst (full-scale random)
//   2600..3799  clean ECG        <-- "post-noise" window used for the comparison
//   3800..4099  flat-line (constant 0)
//   4100..5099  clean ECG
//   5100..5299  saturation (constant MAX code)
//   5300..6299  clean ECG
//
// The ECG is SYNTHETIC illustrative data (not measured, not MIT-BIH).
// Results below only describe this stimulus and these parameter values.
//==============================================================================
module tb_ecg_sqi_top;
    localparam DATA_W = 12;
    localparam FS     = 250;
    localparam BEAT   = 200;
    localparam R_POS  = 60;
    localparam CLK_PER_SAMPLE = 8;
    localparam NSAMP  = 6300;

    reg clk = 0, rst_n = 0;
    reg signed [DATA_W-1:0] sample_in = 0;
    reg sample_valid = 0;
    always #5 clk = ~clk;

    // ---------------- DUTs ----------------
    wire sqi_good_f, bad_f, flat_f, sat_f, noise_f, rp_f, bv_f, bu_f;
    wire [9:0] bpm_f; wire signed [DATA_W+1:0] th_f;
    wire sqi_good_b, bad_b, flat_b, sat_b, noise_b, rp_b, bv_b, bu_b;
    wire [9:0] bpm_b; wire signed [DATA_W+1:0] th_b;

    ecg_sqi_top #(.SQI_ENABLE(1), .DATA_W(DATA_W), .FS(FS)) dut_frz (
        .clk(clk), .rst_n(rst_n), .sample_in(sample_in), .sample_valid(sample_valid),
        .sqi_good(sqi_good_f), .bad_signal(bad_f), .flat_flag(flat_f), .sat_flag(sat_f),
        .noise_flag(noise_f), .r_peak(rp_f), .bpm(bpm_f), .bpm_valid(bv_f),
        .bpm_update(bu_f), .th_dbg(th_f));

    ecg_sqi_top #(.SQI_ENABLE(0), .DATA_W(DATA_W), .FS(FS)) dut_base (
        .clk(clk), .rst_n(rst_n), .sample_in(sample_in), .sample_valid(sample_valid),
        .sqi_good(sqi_good_b), .bad_signal(bad_b), .flat_flag(flat_b), .sat_flag(sat_b),
        .noise_flag(noise_b), .r_peak(rp_b), .bpm(bpm_b), .bpm_valid(bv_b),
        .bpm_update(bu_b), .th_dbg(th_b));

    // ---------------- synthetic ECG ----------------
    integer AMP_PCT;                  // beat amplitude scale (+AMP_PCT=50 for small beats)
    integer seed_a = 32'h1234_5678;   // seeds for $random (repeatable)
    integer seed_b = 32'h0BAD_F00D;

    function integer absi(input integer a); absi = (a < 0) ? -a : a; endfunction

    function integer ecg_shape(input integer p);   // clean beat, no noise
        integer v;
        begin
            v = 0;
            if (p >= 30 && p <= 38) begin v = 100 - 25*absi(p-34); if (v < 0) v = 0; end
            else if (p == 57) v = -50;
            else if (p == 58) v = 200;
            else if (p == 59) v = 600;
            else if (p == 60) v = 1000;     // R peak
            else if (p == 61) v = 450;
            else if (p == 62) v = -150;
            else if (p == 63) v = -50;
            else if (p >= 95 && p <= 115) begin v = 200 - 20*absi(p-105); if (v < 0) v = 0; end
            ecg_shape = (v * AMP_PCT) / 100;
        end
    endfunction

    function integer phase_of(input integer idx);
        if (idx < 2000)       phase_of = 0;   // clean
        else if (idx < 2600)  phase_of = 1;   // noise burst
        else if (idx < 3800)  phase_of = 0;
        else if (idx < 4100)  phase_of = 2;   // flat-line
        else if (idx < 5100)  phase_of = 0;
        else if (idx < 5300)  phase_of = 3;   // saturation
        else                  phase_of = 0;
    endfunction

    // ---------------- stimulus ----------------
    integer n, k, ph, val;
    initial begin
        if (!$value$plusargs("AMP_PCT=%d", AMP_PCT)) AMP_PCT = 100;
        $dumpfile("ecg_sqi.vcd");
        $dumpvars(0, tb_ecg_sqi_top);
        repeat (4) @(negedge clk);
        rst_n = 1;
        for (n = 0; n < NSAMP; n = n + 1) begin
            ph = phase_of(n);
            case (ph)
                0: val = ecg_shape(n % BEAT) + (($random(seed_a) & 7) - 3);        // about +-3 LSB noise
                1: val = ($random(seed_b) & 4095) - 2048;                          // full-scale random
                2: val = 0;                                                        // flat-line
                3: val = 2047;                                                     // MAX code
                default: val = 0;
            endcase
            if (val > 2047)  val = 2047;
            if (val < -2048) val = -2048;
            // drive inputs on the falling edge -> no race with the DUT's posedge logic
            @(negedge clk);
            sample_in    = val[DATA_W-1:0];
            sample_valid = 1;
            @(negedge clk);
            sample_valid = 0;
            for (k = 2; k < CLK_PER_SAMPLE; k = k + 1) @(negedge clk);
        end
        repeat (40) @(negedge clk);
        report_and_finish;
    end

    // ---------------- sample index tracking ----------------
    integer sidx;  initial sidx = -1;
    always @(posedge clk) if (rst_n && sample_valid) sidx <= sidx + 1;

    // ---------------- bookkeeping ----------------
    // detections per phase window
    integer det_f_clean1, det_b_clean1, det_f_noise, det_b_noise;
    integer det_f_post,   det_b_post;
    integer det_f_flat,   det_b_flat, det_f_sat, det_b_sat;
    integer bpm_f_last, bpm_b_last;
    integer cnt_good_f_noise, cnt_good_f_flat, cnt_good_f_sat;
    integer cnt_flat_flag, cnt_sat_flag, cnt_noise_flag;
    integer th_f_pre, th_f_post, th_b_pre, th_b_post;
    integer errors;

    initial begin
        det_f_clean1=0; det_b_clean1=0; det_f_noise=0; det_b_noise=0;
        det_f_post=0; det_b_post=0; det_f_flat=0; det_b_flat=0; det_f_sat=0; det_b_sat=0;
        bpm_f_last=0; bpm_b_last=0;
        cnt_good_f_noise=0; cnt_good_f_flat=0; cnt_good_f_sat=0;
        cnt_flat_flag=0; cnt_sat_flag=0; cnt_noise_flag=0;
        th_f_pre=0; th_f_post=0; th_b_pre=0; th_b_post=0; errors=0;
    end

    always @(posedge clk) if (rst_n) begin
        // R-peak pulses by phase (use index of the sample that produced the pulse)
        if (rp_f) begin
            if (sidx >= 1000 && sidx < 2000) det_f_clean1 = det_f_clean1 + 1;
            if (sidx >= 2000 && sidx < 2600) det_f_noise  = det_f_noise  + 1;
            if (sidx >= 2600 && sidx < 3800) det_f_post   = det_f_post   + 1;
            if (sidx >= 3800 && sidx < 4100) det_f_flat   = det_f_flat   + 1;
            if (sidx >= 5100 && sidx < 5300) det_f_sat    = det_f_sat    + 1;
        end
        if (rp_b) begin
            if (sidx >= 1000 && sidx < 2000) det_b_clean1 = det_b_clean1 + 1;
            if (sidx >= 2000 && sidx < 2600) det_b_noise  = det_b_noise  + 1;
            if (sidx >= 2600 && sidx < 3800) det_b_post   = det_b_post   + 1;
            if (sidx >= 3800 && sidx < 4100) det_b_flat   = det_b_flat   + 1;
            if (sidx >= 5100 && sidx < 5300) det_b_sat    = det_b_sat    + 1;
        end
        // SQI status sampled once per sample (at sample_valid)
        if (sample_valid) begin
            if (sidx >= 2100 && sidx < 2600 && !sqi_good_f) cnt_good_f_noise = cnt_good_f_noise + 1;
            if (sidx >= 3900 && sidx < 4100 && !sqi_good_f) cnt_good_f_flat  = cnt_good_f_flat  + 1;
            if (sidx >= 5150 && sidx < 5300 && !sqi_good_f) cnt_good_f_sat   = cnt_good_f_sat   + 1;
            if (sidx >= 3900 && sidx < 4100 && flat_f) cnt_flat_flag  = cnt_flat_flag  + 1;
            if (sidx >= 5150 && sidx < 5300 && sat_f)  cnt_sat_flag   = cnt_sat_flag   + 1;
            if (sidx >= 2100 && sidx < 2600 && noise_f) cnt_noise_flag = cnt_noise_flag + 1;
            if (sidx == 1990) begin th_f_pre = th_f; th_b_pre = th_b; end
            if (sidx == 2598) begin th_f_post = th_f; th_b_post = th_b; end
        end
        if (bu_f) bpm_f_last = bpm_f;
        if (bu_b) bpm_b_last = bpm_b;
    end

    // log SQI transitions and BPM updates
    reg sg_prev = 0;
    always @(posedge clk) if (rst_n) begin
        if (sample_valid && sqi_good_f !== sg_prev) begin
            $display("[%0t] sample %0d : sqi_good -> %0d  (flat=%0b sat=%0b noise=%0b)",
                     $time, sidx, sqi_good_f, flat_f, sat_f, noise_f);
            sg_prev <= sqi_good_f;
        end
        if (bu_f && sidx > 1900 && sidx < 3800)
            $display("[%0t] sample %0d : FREEZE  bpm_update = %0d (valid=%0b)", $time, sidx, bpm_f, bv_f);
        if (bu_b && sidx > 1900 && sidx < 3800)
            $display("[%0t] sample %0d : BASE    bpm_update = %0d (valid=%0b)", $time, sidx, bpm_b, bv_b);
    end

    task check(input cond, input [255*8-1:0] msg);
        begin
            if (cond) $display("  PASS : %0s", msg);
            else begin $display("  FAIL : %0s", msg); errors = errors + 1; end
        end
    endtask

    task report_and_finish;
        begin
            $display("");
            $display("================ RESULTS (synthetic stimulus, AMP_PCT=%0d) ================", AMP_PCT);
            $display("Expected R-peaks: clean(1000..1999)=5  post-noise(2600..3799)=6");
            $display("                      freeze-ON   baseline");
            $display("clean   detections :  %0d           %0d", det_f_clean1, det_b_clean1);
            $display("noise   detections :  %0d           %0d   (false beats during burst)", det_f_noise, det_b_noise);
            $display("post-noise detects :  %0d           %0d   (6 real beats)", det_f_post, det_b_post);
            $display("flat-line detects  :  %0d           %0d", det_f_flat, det_b_flat);
            $display("saturation detects :  %0d           %0d", det_f_sat, det_b_sat);
            $display("threshold before burst / at end of burst : freeze %0d -> %0d   baseline %0d -> %0d",
                     th_f_pre, th_f_post, th_b_pre, th_b_post);
            $display("last BPM            :  %0d           %0d   (ideal 75)", bpm_f_last, bpm_b_last);
            $display("--------------------------------------------------------------");
            check(det_f_clean1 == 5,                "freeze build finds all 5 clean-phase beats");
            check(det_b_clean1 == 5,                "baseline finds all 5 clean-phase beats");
            check(det_f_noise  <= 1,                "freeze build suppresses (almost) all R-peaks during the noise burst");
            check(th_f_post == th_f_pre || (th_f_post - th_f_pre) < 100 && (th_f_pre - th_f_post) < 100,
                                                    "threshold stayed (nearly) frozen through the noise burst");
            check(cnt_good_f_noise > 400,           "sqi_good low for most of the noise burst");
            check(cnt_noise_flag   > 400,           "noise flag set during the burst");
            check(cnt_flat_flag    > 100,           "flat-line flag set during flat-line phase");
            check(cnt_good_f_flat  > 150,           "sqi_good low during flat-line phase");
            check(cnt_sat_flag     > 100,           "saturation flag set during saturation phase");
            check(cnt_good_f_sat   > 100,           "sqi_good low during saturation phase");
            check(det_f_flat == 0 && det_f_sat == 0,"no R-peaks reported during flat-line / saturation");
            check(det_f_post   >= 5,                "freeze build keeps >=5 of 6 post-noise beats (<=1 may be lost to SQI recovery time)");
            $display("  INFO : baseline kept %0d of 6 post-noise beats, freeze build kept %0d of 6", det_b_post, det_f_post);
            check(bpm_f_last >= 73 && bpm_f_last <= 77, "freeze build final BPM is about 75");
            $display("");
            if (errors == 0) $display("ALL CHECKS PASSED");
            else             $display("%0d CHECK(S) FAILED", errors);
            $finish;
        end
    endtask
endmodule
