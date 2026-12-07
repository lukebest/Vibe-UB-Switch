// Spec-driven FEC test: RS(128,120) GF(256) T=4 (1..4 err correct, 5 fail)
// and T=2 (1..2 err correct, 3 fail), plus vibe_pcs_tx_fec -> vibe_pcs_rx_fec.
`timescale 1ns/1ps
module tc_rs_fec_correct;
  `include "vibe_ub_params.vh"
  `include "vibe_ub_fn.vh"

  logic         clk, rst_n;
  integer       fail;

  // Encoder DUT
  logic         enc_start, enc_vld, enc_rdy, enc_done;
  logic [7:0]   enc_sym;
  logic [63:0]  enc_par;
  vibe_rs128_120_enc u_enc (
    .clk(clk), .rst_n(rst_n), .start(enc_start),
    .in_vld(enc_vld), .in_sym(enc_sym), .in_ready(enc_rdy),
    .done(enc_done), .parity(enc_par)
  );

  // Decoder T=4 DUT
  logic         d4_start, d4_vld, d4_rdy, d4_done, d4_fail;
  logic [7:0]   d4_sym;
  logic [959:0] d4_out;
  vibe_rs128_120_dec #(.TMAX(4)) u_dec4 (
    .clk(clk), .rst_n(rst_n), .start(d4_start),
    .in_vld(d4_vld), .in_sym(d4_sym), .in_ready(d4_rdy),
    .done(d4_done), .fec_fail(d4_fail), .data_out(d4_out)
  );

  // Decoder T=2 DUT
  logic         d2_start, d2_vld, d2_rdy, d2_done, d2_fail;
  logic [7:0]   d2_sym;
  logic [959:0] d2_out;
  vibe_rs128_120_dec #(.TMAX(2)) u_dec2 (
    .clk(clk), .rst_n(rst_n), .start(d2_start),
    .in_vld(d2_vld), .in_sym(d2_sym), .in_ready(d2_rdy),
    .done(d2_done), .fec_fail(d2_fail), .data_out(d2_out)
  );

  // PCS TX/RX FEC window path DUTs
  logic [2:0]    fec_mode;
  logic [959:0]  tx_win, rx_win;
  logic          tx_win_vld, tx_win_rdy, cw_vld, cw_rdy;
  logic [1023:0] cw_data;
  logic [511:0]  beat_data;
  logic          beat_vld, beat_rdy, rx_win_vld, rx_win_rdy, rx_fec_fail;

  vibe_pcs_tx_fec u_tx_fec (
    .clk(clk), .rst_n(rst_n), .fec_mode(fec_mode),
    .win_data(tx_win), .win_vld(tx_win_vld), .win_ready(tx_win_rdy),
    .cw_data(cw_data), .cw_vld(cw_vld), .cw_ready(cw_rdy)
  );
  vibe_pcs_rx_fec u_rx_fec (
    .clk(clk), .rst_n(rst_n), .fec_mode(fec_mode),
    .beat_data(beat_data), .beat_vld(beat_vld), .beat_ready(beat_rdy),
    .win_data(rx_win), .win_vld(rx_win_vld), .win_ready(rx_win_rdy),
    .am_gap(1'b0), .fec_fail(rx_fec_fail)
  );

  initial clk = 0;
  always #1 clk = ~clk;

  logic [959:0]  orig_msg, orig_msg2;
  logic [1023:0] clean_cw;

  task automatic run_dec4;
    input [1023:0] cw_in;
    input          exp_fail;
    input [8*40-1:0] tag;
    integer k;
    begin
      @(negedge clk);
      d4_start = 1; d4_vld = 0; d4_sym = 0;
      @(posedge clk);
      @(negedge clk);
      d4_start = 0;
      for (k = 0; k < 128; k = k + 1) begin
        while (!d4_rdy) @(posedge clk);
        @(negedge clk);
        d4_sym = cw_in[1023 - 8*k -: 8];
        d4_vld = 1;
        @(posedge clk);
      end
      @(negedge clk);
      d4_vld = 0;
      k = 0;
      while (!d4_done && k < 100) begin
        @(posedge clk);
        k = k + 1;
      end
      if (!d4_done || (d4_fail !== exp_fail) || (!exp_fail && (d4_out !== orig_msg))) begin
        $display("FAIL tc_rs_fec_correct (%0s): done=%0b fail=%0b (exp %0b) eq=%0b",
                 tag, d4_done, d4_fail, exp_fail, (d4_out === orig_msg));
        fail = 1;
      end
    end
  endtask

  task automatic run_dec2;
    input [1023:0] cw_in;
    input          exp_fail;
    input [8*40-1:0] tag;
    integer k;
    begin
      @(negedge clk);
      d2_start = 1; d2_vld = 0; d2_sym = 0;
      @(posedge clk);
      @(negedge clk);
      d2_start = 0;
      for (k = 0; k < 128; k = k + 1) begin
        while (!d2_rdy) @(posedge clk);
        @(negedge clk);
        d2_sym = cw_in[1023 - 8*k -: 8];
        d2_vld = 1;
        @(posedge clk);
      end
      @(negedge clk);
      d2_vld = 0;
      k = 0;
      while (!d2_done && k < 100) begin
        @(posedge clk);
        k = k + 1;
      end
      if (!d2_done || (d2_fail !== exp_fail) || (!exp_fail && (d2_out !== orig_msg))) begin
        $display("FAIL tc_rs_fec_correct (%0s): done=%0b fail=%0b (exp %0b) eq=%0b",
                 tag, d2_done, d2_fail, exp_fail, (d2_out === orig_msg));
        fail = 1;
      end
    end
  endtask

  function automatic [1023:0] flip_byte;
    input [1023:0] cw;
    input integer  idx;
    input [7:0]    mask;
    begin
      flip_byte = cw ^ ({{1016{1'b0}}, mask} << ((127 - idx) * 8));
    end
  endfunction

  task automatic run_pcs_fec_pair;
    input [2:0] mode_i;
    input integer nerr_a;
    input [8*40-1:0] tag;
    logic [1023:0] cwa_q, cwb_q;
    integer t, got_n, fail_seen;
    begin
      fec_mode   = mode_i;
      tx_win_vld = 0; cw_rdy = 1; beat_vld = 0; beat_data = 0; rx_win_rdy = 1;
      repeat (2) @(posedge clk);

      // Push w0 & w1 into vibe_pcs_tx_fec
      while (!tx_win_rdy) @(posedge clk);
      @(negedge clk); tx_win = orig_msg;  tx_win_vld = 1; @(posedge clk);
      @(negedge clk); tx_win = orig_msg2; tx_win_vld = 1; @(posedge clk);
      @(negedge clk); tx_win_vld = 0;

      // Capture 2 encoded codewords
      t = 0;
      while (!cw_vld && t < 300) begin @(posedge clk); t = t + 1; end
      cwa_q = cw_data;
      @(posedge clk);
      t = 0;
      while (!cw_vld && t < 300) begin @(posedge clk); t = t + 1; end
      cwb_q = cw_data;

      // Inject symbol errors into codeword A
      if (nerr_a >= 1) cwa_q = flip_byte(cwa_q, 3,   8'hA5);
      if (nerr_a >= 2) cwa_q = flip_byte(cwa_q, 45,  8'h3C);
      if (nerr_a >= 3) cwa_q = flip_byte(cwa_q, 99,  8'h5A);
      if (nerr_a >= 4) cwa_q = flip_byte(cwa_q, 124, 8'h1F);

      got_n = 0; fail_seen = 0;
      // Feed cwa_q (hi 512 then lo 512)
      @(negedge clk);
      while (!beat_rdy) @(posedge clk);
      beat_data = cwa_q[1023:512]; beat_vld = 1; @(posedge clk);
      @(negedge clk); beat_vld = 0;
      while (!beat_rdy) @(posedge clk);
      @(negedge clk);
      beat_data = cwa_q[511:0]; beat_vld = 1; @(posedge clk);
      @(negedge clk); beat_vld = 0;

      for (t = 0; t < 120; t = t + 1) begin
        @(posedge clk);
        if (rx_fec_fail) fail_seen = 1;
        if (rx_win_vld && got_n == 0) begin
          if (rx_win !== orig_msg) begin
            $display("FAIL tc_rs_fec_correct (%0s): cwA mismatch", tag);
            fail = 1;
          end
          got_n = 1;
        end
      end
      if (fail_seen || got_n != 1) begin
        $display("FAIL tc_rs_fec_correct (%0s): fail_seen=%0b got_n=%0d", tag, fail_seen, got_n);
        fail = 1;
      end

      // Flush cwb_q cleanly
      while (!beat_rdy) @(posedge clk);
      @(negedge clk); beat_data = cwb_q[1023:512]; beat_vld = 1; @(posedge clk);
      @(negedge clk); beat_vld = 0;
      while (!beat_rdy) @(posedge clk);
      @(negedge clk); beat_data = cwb_q[511:0]; beat_vld = 1; @(posedge clk);
      @(negedge clk); beat_vld = 0;
      t = 0;
      while (!rx_win_vld && t < 80) begin @(posedge clk); t = t + 1; end
      if (!rx_win_vld || rx_win !== orig_msg2) begin
        $display("FAIL tc_rs_fec_correct (%0s): cwB mismatch", tag);
        fail = 1;
      end
      @(posedge clk);
    end
  endtask

  integer i;
  logic [1023:0] err_cw;

  initial begin
    fail = 0;
    rst_n = 0;
    enc_start = 0; enc_vld = 0; enc_sym = 0;
    d4_start = 0; d4_vld = 0; d4_sym = 0;
    d2_start = 0; d2_vld = 0; d2_sym = 0;
    fec_mode = VIBE_FEC_T4;
    tx_win = 0; tx_win_vld = 0; cw_rdy = 1;
    beat_data = 0; beat_vld = 0; rx_win_rdy = 1;

    for (i = 0; i < 120; i = i + 1) begin
      orig_msg[959 - 8*i -: 8]  = 8'(i * 7 + 8'h13);
      orig_msg2[959 - 8*i -: 8] = 8'(i * 11 + 8'hA1);
    end

    repeat (4) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);

    // Generate clean RS(128,120) codeword
    @(negedge clk); enc_start = 1; @(posedge clk);
    @(negedge clk); enc_start = 0;
    for (i = 0; i < 120; i = i + 1) begin
      while (!enc_rdy) @(posedge clk);
      @(negedge clk);
      enc_sym = orig_msg[959 - 8*i -: 8];
      enc_vld = 1;
      @(posedge clk);
    end
    @(negedge clk); enc_vld = 0;
    i = 0;
    while (!enc_done && i < 20) begin @(posedge clk); i = i + 1; end
    clean_cw = {orig_msg, enc_par};

    // T=4: 0, 1, 2, 3, 4 errors (data + parity) must correct; 5 must fail
    run_dec4(clean_cw, 1'b0, "T4_0err");
    run_dec4(flip_byte(clean_cw, 0, 8'h7F), 1'b0, "T4_1err");
    err_cw = flip_byte(clean_cw, 12, 8'h9A);
    err_cw = flip_byte(err_cw, 125, 8'h04);
    run_dec4(err_cw, 1'b0, "T4_2err");
    err_cw = flip_byte(err_cw, 55, 8'hE1);
    run_dec4(err_cw, 1'b0, "T4_3err");
    err_cw = flip_byte(err_cw, 119, 8'h22);
    run_dec4(err_cw, 1'b0, "T4_4err");
    err_cw = flip_byte(err_cw, 80, 8'h19);
    run_dec4(err_cw, 1'b1, "T4_5err_uncorr");

    // T=2: 1 & 2 errors correct; 3 errors fail
    err_cw = flip_byte(clean_cw, 5, 8'h33);
    err_cw = flip_byte(err_cw, 121, 8'h88);
    run_dec2(err_cw, 1'b0, "T2_2err");
    err_cw = flip_byte(err_cw, 77, 8'h44);
    run_dec2(err_cw, 1'b1, "T2_3err_uncorr");

    // Window-level PCS TX/RX FEC in T=4 (4 errors) and T=2 (2 errors)
    run_pcs_fec_pair(VIBE_FEC_T4, 4, "pcs_fec_T4_4err");
    run_pcs_fec_pair(VIBE_FEC_T2, 2, "pcs_fec_T2_2err");

    if (!fail) $display("PASS tc_rs_fec_correct");
    $finish;
  end
endmodule
