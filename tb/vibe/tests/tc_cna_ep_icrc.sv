// Spec-driven CFG6 endpoint ICRC-32 test:
// 1) Valid 60B CFG6 with CCI/LBF masked to 0xFF + mgmt_nw_ready backpressure.
// 2) Corrupted payload or ICRC drops packet and pulses icrc_fail.
// 3) Mutating CCI/LBF (bytes 8..10) preserves ICRC validity per UB 2.0 §5.3.7.
`timescale 1ns/1ps
module tc_cna_ep_icrc;
  `include "vibe_tb_defs.svh"

  logic         clk, rst_n, cna_written, icrc_fail;
  logic [15:0]  cna;
  logic [3:0]   fab_mgmt_cfg6_hit, consume, mgmt_nw_vld, mgmt_nw_ready;
  logic [511:0] fab_mgmt_cfg6_data [0:3];
  wire  [511:0] mgmt_nw_data [0:3];
  integer       fail, p, cyc, fail_pulses;

  initial clk = 0;
  always #1 clk = ~clk;

  vibe_cna_ep u_c (
    .clk(clk), .rst_n(rst_n), .cna(cna), .cna_written(cna_written),
    .fab_mgmt_cfg6_hit(fab_mgmt_cfg6_hit), .fab_mgmt_cfg6_data(fab_mgmt_cfg6_data),
    .mgmt_fab_cfg6_consume(consume), .mgmt_nw_data(mgmt_nw_data),
    .mgmt_nw_vld(mgmt_nw_vld), .mgmt_nw_ready(mgmt_nw_ready), .icrc_fail(icrc_fail)
  );

  always @(posedge clk) begin
    if (rst_n && icrc_fail)
      fail_pulses <= fail_pulses + 1;
  end

  logic [511:0] pkt60, bad_pkt, mut_cci_pkt;
  logic         cons_seen;

  initial begin
    fail = 0; fail_pulses = 0;
    rst_n = 0; cna = 16'h2222; cna_written = 1;
    fab_mgmt_cfg6_hit = 4'd0; mgmt_nw_ready = 4'b0000;
    for (p = 0; p < 4; p = p + 1) fab_mgmt_cfg6_data[p] = 512'd0;
    repeat (4) @(posedge clk);
    rst_n = 1;
    @(posedge clk);

    // 1) Valid 60B (3-flit) CFG6 beat + 10-cycle mgmt_nw_ready backpressure
    pkt60 = vibe_tb_mk_beat(vibe_tb_mk_flit(
        4'd6, 2'b00, 4'd2, 16'h0009, 16'h2222, vibe_tb_plen_nflit(3),
        16'h1234, 8'hA5, 3'd0, 8'h10));
    pkt60[351:64] = {288{1'b1}} ^ 288'hCAFE_BABE_1234_5678_9ABC_DEF0;
    pkt60 = vibe_tb_with_cfg6_icrc(pkt60);

    @(negedge clk);
    fab_mgmt_cfg6_data[0] = pkt60;
    fab_mgmt_cfg6_hit[0]  = 1'b1;
    #1;
    cons_seen = consume[0];
    @(posedge clk);
    @(negedge clk);
    fab_mgmt_cfg6_hit[0] = 1'b0;

    cyc = 0;
    while (!mgmt_nw_vld[0] && cyc < 100) begin
      @(posedge clk);
      cyc = cyc + 1;
    end
    if (!cons_seen || !mgmt_nw_vld[0] || fail_pulses != 0) begin
      $display("FAIL tc_cna_ep_icrc (valid 60B): cons=%0b vld=%0b fail_p=%0d",
               cons_seen, mgmt_nw_vld[0], fail_pulses);
      fail = 1;
    end
    // Hold mgmt_nw_ready[0]=0 for 10 cycles and confirm vld/data stay stable
    repeat (10) begin
      @(posedge clk);
      if (!mgmt_nw_vld[0] || mgmt_nw_data[0] !== pkt60) begin
        $display("FAIL tc_cna_ep_icrc (backpressure): vld=%0b data mismatch", mgmt_nw_vld[0]);
        fail = 1;
      end
    end
    @(negedge clk);
    mgmt_nw_ready = 4'b1111;
    @(posedge clk);
    @(negedge clk);
    if (mgmt_nw_vld[0]) begin
      $display("FAIL tc_cna_ep_icrc: mgmt_nw_vld did not clear after ready");
      fail = 1;
    end

    // 2) Bad ICRC -> drop + icrc_fail pulse
    fail_pulses = 0;
    bad_pkt = pkt60 ^ (512'd1 << 500);
    @(negedge clk);
    fab_mgmt_cfg6_data[1] = bad_pkt;
    fab_mgmt_cfg6_hit[1]  = 1'b1;
    #1;
    cons_seen = consume[1];
    @(posedge clk);
    @(negedge clk);
    fab_mgmt_cfg6_hit[1] = 1'b0;
    repeat (80) @(posedge clk);
    if (!cons_seen || fail_pulses != 1 || mgmt_nw_vld[1]) begin
      $display("FAIL tc_cna_ep_icrc (bad ICRC): cons=%0b fail_p=%0d vld=%0b",
               cons_seen, fail_pulses, mgmt_nw_vld[1]);
      fail = 1;
    end

    // 3) Mutate CCI/LBF bytes (bi=8..10 = bits [439:416]) -> ICRC must still pass!
    fail_pulses = 0;
    mut_cci_pkt = pkt60;
    mut_cci_pkt[439:416] = 24'h00_00_01;
    @(negedge clk);
    fab_mgmt_cfg6_data[2] = mut_cci_pkt;
    fab_mgmt_cfg6_hit[2]  = 1'b1;
    #1;
    cons_seen = consume[2];
    @(posedge clk);
    @(negedge clk);
    fab_mgmt_cfg6_hit[2] = 1'b0;
    cyc = 0;
    while (!mgmt_nw_vld[2] && cyc < 100) begin
      @(posedge clk);
      cyc = cyc + 1;
    end
    if (!cons_seen || !mgmt_nw_vld[2] || fail_pulses != 0 || mgmt_nw_data[2] !== mut_cci_pkt) begin
      $display("FAIL tc_cna_ep_icrc (CCI/LBF mask): cons=%0b vld=%0b fail_p=%0d",
               cons_seen, mgmt_nw_vld[2], fail_pulses);
      fail = 1;
    end

    if (!fail) $display("PASS tc_cna_ep_icrc");
    $finish;
  end
endmodule
