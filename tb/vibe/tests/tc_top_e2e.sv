// Spec-driven full-chip E2E test (ZERO credit/VOQ forces):
// 1) CFG3 forward path: Peer0 -> Port0 -> Fabric (route table) -> Port1 -> Peer1.
// 2) Valid-ICRC CFG6 management echo: Peer0 -> Port0 -> Fabric -> CNA_EP -> Port0 -> Peer0 (irq_logic=0).
// 3) Bad-ICRC CFG6 drop: valid link/BCRC/FEC over corrupted CFG6 ICRC -> icrc_fail -> sticky irq_logic=1 -> cfg_wr clear.
`timescale 1ns/1ps
module tc_top_e2e;
  `include "vibe_tb_defs.svh"

  logic         clk_fab, rst_n;
  logic         txclk_0, txclk_1, txclk_2, txclk_3;
  logic         rxclk_0, rxclk_1, rxclk_2, rxclk_3;
  logic [511:0] pcs_pma_txdata_0, pcs_pma_txdata_1, pcs_pma_txdata_2, pcs_pma_txdata_3;
  logic [511:0] pma_pcs_rxdata_0, pma_pcs_rxdata_1, pma_pcs_rxdata_2, pma_pcs_rxdata_3;
  logic         cfg_wr_vld, cfg_wr_ready, irq_logic;
  logic [3:0]   cfg_wr_cmd;
  logic [15:0]  cfg_wr_idx;
  logic [31:0]  cfg_wr_data;
  integer       fail, i, cyc;

  // Peer 0 <-> DUT Port 0, Peer 1 <-> DUT Port 1
  logic         p0_rst, p0_lgo, p0_ftv, p0_ftr, p0_frv, p0_frr, p0_mv, p0_mr;
  logic         p0_up, p0_dis, p0_rty, p0_pe, p0_fc, p0_rxo, p0_afo, p0_c0;
  logic [511:0] p0_tx, p0_rx, p0_fab_tx, p0_fab_rx, p0_mgmt;
  logic [639:0] p0_cfg0;

  logic         p1_rst, p1_lgo, p1_ftv, p1_ftr, p1_frv, p1_frr, p1_mv, p1_mr;
  logic         p1_up, p1_dis, p1_rty, p1_pe, p1_fc, p1_rxo, p1_afo, p1_c0;
  logic [511:0] p1_tx, p1_rx, p1_fab_tx, p1_fab_rx, p1_mgmt;
  logic [639:0] p1_cfg0;

  initial clk_fab = 0;
  always #1 clk_fab = ~clk_fab;
  initial begin
    txclk_0 = 0; txclk_1 = 0; txclk_2 = 0; txclk_3 = 0;
  end
  always #2 txclk_0 = ~txclk_0;
  always #2 txclk_1 = ~txclk_1;
  always #2 txclk_2 = ~txclk_2;
  always #2 txclk_3 = ~txclk_3;
  assign rxclk_0 = txclk_0;
  assign rxclk_1 = txclk_1;
  assign rxclk_2 = txclk_2;
  assign rxclk_3 = txclk_3;

  // Symmetric valid-beat PMA bridges between Peer0<->DUT.Port0 and Peer1<->DUT.Port1
  logic [511:0] br_p0_to_d0, br_d0_to_p0, br_p1_to_d1, br_d1_to_p1;
  always @(posedge txclk_0) begin
    if (u_peer0.afifo_pma_lane_vld)
      br_p0_to_d0 <= {u_peer0.afifo_pma_lane3, u_peer0.afifo_pma_lane2,
                      u_peer0.afifo_pma_lane1, u_peer0.afifo_pma_lane0};
    if (dut.g_port[0].u_port.afifo_pma_lane_vld)
      br_d0_to_p0 <= {dut.g_port[0].u_port.afifo_pma_lane3, dut.g_port[0].u_port.afifo_pma_lane2,
                      dut.g_port[0].u_port.afifo_pma_lane1, dut.g_port[0].u_port.afifo_pma_lane0};
  end
  always @(posedge txclk_1) begin
    if (u_peer1.afifo_pma_lane_vld)
      br_p1_to_d1 <= {u_peer1.afifo_pma_lane3, u_peer1.afifo_pma_lane2,
                      u_peer1.afifo_pma_lane1, u_peer1.afifo_pma_lane0};
    if (dut.g_port[1].u_port.afifo_pma_lane_vld)
      br_d1_to_p1 <= {dut.g_port[1].u_port.afifo_pma_lane3, dut.g_port[1].u_port.afifo_pma_lane2,
                      dut.g_port[1].u_port.afifo_pma_lane1, dut.g_port[1].u_port.afifo_pma_lane0};
  end

  assign pma_pcs_rxdata_0 = br_p0_to_d0;
  assign p0_rx            = br_d0_to_p0;
  assign pma_pcs_rxdata_1 = br_p1_to_d1;
  assign p1_rx            = br_d1_to_p1;
  assign pma_pcs_rxdata_2 = 512'd0;
  assign pma_pcs_rxdata_3 = 512'd0;

  vibe_ub_switch dut (
    .clk_fab(clk_fab), .rst_n(rst_n),
    .txclk_0(txclk_0), .txclk_1(txclk_1), .txclk_2(txclk_2), .txclk_3(txclk_3),
    .rxclk_0(rxclk_0), .rxclk_1(rxclk_1), .rxclk_2(rxclk_2), .rxclk_3(rxclk_3),
    .pcs_pma_txdata_0(pcs_pma_txdata_0), .pcs_pma_txdata_1(pcs_pma_txdata_1),
    .pcs_pma_txdata_2(pcs_pma_txdata_2), .pcs_pma_txdata_3(pcs_pma_txdata_3),
    .pma_pcs_rxdata_0(pma_pcs_rxdata_0), .pma_pcs_rxdata_1(pma_pcs_rxdata_1),
    .pma_pcs_rxdata_2(pma_pcs_rxdata_2), .pma_pcs_rxdata_3(pma_pcs_rxdata_3),
    .cfg_wr_vld(cfg_wr_vld), .cfg_wr_ready(cfg_wr_ready),
    .cfg_wr_cmd(cfg_wr_cmd), .cfg_wr_idx(cfg_wr_idx), .cfg_wr_data(cfg_wr_data),
    .irq_logic(irq_logic)
  );

  vibe_port u_peer0 (
    .clk_fab(clk_fab), .rst_n(rst_n), .port_rst(p0_rst), .device_rst(1'b0),
    .lmsm_go(p0_lgo), .txclk(txclk_0), .rxclk(rxclk_0),
    .pcs_pma_txdata(p0_tx), .pma_pcs_rxdata(p0_rx),
    .fab_nw_data(p0_fab_tx), .fab_nw_vld(p0_ftv), .fab_nw_ready(p0_ftr),
    .nw_fab_data(p0_fab_rx), .nw_fab_vld(p0_frv), .nw_fab_ready(p0_frr),
    .mgmt_nw_data(p0_mgmt), .mgmt_nw_vld(p0_mv), .mgmt_nw_ready(p0_mr),
    .status_up(p0_up), .disabled(p0_dis),
    .retry_error(p0_rty), .proto_err(p0_pe), .fc_ovf(p0_fc),
    .rx_ovf(p0_rxo), .afifo_ovf(p0_afo), .cfg0_hit(p0_c0), .cfg0_data(p0_cfg0)
  );

  vibe_port u_peer1 (
    .clk_fab(clk_fab), .rst_n(rst_n), .port_rst(p1_rst), .device_rst(1'b0),
    .lmsm_go(p1_lgo), .txclk(txclk_1), .rxclk(rxclk_1),
    .pcs_pma_txdata(p1_tx), .pma_pcs_rxdata(p1_rx),
    .fab_nw_data(p1_fab_tx), .fab_nw_vld(p1_ftv), .fab_nw_ready(p1_ftr),
    .nw_fab_data(p1_fab_rx), .nw_fab_vld(p1_frv), .nw_fab_ready(p1_frr),
    .mgmt_nw_data(p1_mgmt), .mgmt_nw_vld(p1_mv), .mgmt_nw_ready(p1_mr),
    .status_up(p1_up), .disabled(p1_dis),
    .retry_error(p1_rty), .proto_err(p1_pe), .fc_ovf(p1_fc),
    .rx_ovf(p1_rxo), .afifo_ovf(p1_afo), .cfg0_hit(p1_c0), .cfg0_data(p1_cfg0)
  );

  task automatic cfgw;
    input [3:0]  cmd;
    input [15:0] idx;
    input [31:0] data;
    begin
      @(negedge clk_fab);
      cfg_wr_cmd = cmd; cfg_wr_idx = idx; cfg_wr_data = data; cfg_wr_vld = 1'b1;
      @(posedge clk_fab);
      @(negedge clk_fab);
      cfg_wr_vld = 1'b0;
      repeat (2) @(posedge clk_fab);
    end
  endtask

  task automatic send_p0;
    input [511:0] pkt;
    integer w;
    begin
      w = 0;
      @(negedge clk_fab);
      while (!p0_ftr && w < 200) begin @(posedge clk_fab); w = w + 1; end
      if (!p0_ftr) begin
        $display("FAIL tc_top_e2e: send_p0 timeout waiting p0_ftr");
        fail = 1;
      end else begin
        p0_fab_tx = pkt;
        p0_ftv    = 1'b1;
        @(posedge clk_fab);
        @(negedge clk_fab);
        p0_ftv    = 1'b0;
      end
    end
  endtask

  logic [511:0] cfg3_pkt, cfg6_pkt, bad_cfg6_pkt;
  logic         got_p1_fwd, got_p0_cfg6, step3_active, got_bad_echo;

  always @(posedge clk_fab) begin
    if (rst_n) begin
      if (p1_frv && p1_frr && p1_fab_rx === cfg3_pkt)
        got_p1_fwd <= 1'b1;
      if (p0_frv && p0_frr && p0_fab_rx === cfg6_pkt)
        got_p0_cfg6 <= 1'b1;
      if (step3_active && p0_frv && p0_frr)
        got_bad_echo <= 1'b1;
    end
  end

  initial begin
    fail = 0;
    got_p1_fwd = 0; got_p0_cfg6 = 0; step3_active = 0; got_bad_echo = 0;
    rst_n = 0;
    br_p0_to_d0 = 0; br_d0_to_p0 = 0; br_p1_to_d1 = 0; br_d1_to_p1 = 0;
    cfg_wr_vld = 0; cfg_wr_cmd = 0; cfg_wr_idx = 0; cfg_wr_data = 0;
    p0_rst = 0; p0_lgo = 0; p0_ftv = 0; p0_frr = 1; p0_mv = 0; p0_fab_tx = 0; p0_mgmt = 0;
    p1_rst = 0; p1_lgo = 0; p1_ftv = 0; p1_frr = 1; p1_mv = 0; p1_fab_tx = 0; p1_mgmt = 0;

    repeat (8) @(posedge clk_fab);
    rst_n = 1;
    repeat (6) @(posedge clk_fab);

    // Program CNA=0x2222, route dest=0x0005 -> port 1 (4'b0010)
    cfgw(VIBE_TB_CMD_CNA,   16'd0,    32'h0000_2222);
    cfgw(VIBE_TB_CMD_ROUTE, 16'h0005, 32'h0000_0002);

    // Bring up Peer0<->Port0 and Peer1<->Port1 links via LMSM AM lock
    force u_peer0.u_lmsm.am_locked              = 4'b1111;
    force u_peer0.u_lmsm.lid_bad                = 1'b0;
    force u_peer1.u_lmsm.am_locked              = 4'b1111;
    force u_peer1.u_lmsm.lid_bad                = 1'b0;
    force dut.g_port[0].u_port.u_lmsm.am_locked = 4'b1111;
    force dut.g_port[0].u_port.u_lmsm.lid_bad   = 1'b0;
    force dut.g_port[1].u_port.u_lmsm.am_locked = 4'b1111;
    force dut.g_port[1].u_port.u_lmsm.lid_bad   = 1'b0;
    @(negedge clk_fab);
    p0_lgo = 1; p1_lgo = 1;
    cfg_wr_cmd = VIBE_TB_CMD_LMSMGO; cfg_wr_idx = 16'd0; cfg_wr_vld = 1;
    @(posedge clk_fab);
    @(negedge clk_fab);
    cfg_wr_cmd = VIBE_TB_CMD_LMSMGO; cfg_wr_idx = 16'd1; cfg_wr_vld = 1;
    @(posedge clk_fab);
    @(negedge clk_fab);
    p0_lgo = 0; p1_lgo = 0; cfg_wr_vld = 0;

    i = 0;
    while (!(p0_up && p1_up && dut.status_up[0] && dut.status_up[1]) && i < 64) begin
      @(posedge clk_fab); i = i + 1;
    end
    if (!(p0_up && p1_up && dut.status_up[0] && dut.status_up[1])) begin
      $display("FAIL tc_top_e2e: links did not come up");
      $finish;
    end

    // Hold ST_ACTIVE without credit forces (credits initialize via INIT_CREDITS=128)
    force u_peer0.u_lmsm.st              = 5'd9;
    force u_peer1.u_lmsm.st              = 5'd9;
    force dut.g_port[0].u_port.u_lmsm.st = 5'd9;
    force dut.g_port[1].u_port.u_lmsm.st = 5'd9;
    repeat (4) @(posedge clk_fab);

    // 1) CFG3 forward: Peer0 -> DUT Port0 -> Fabric -> DUT Port1 -> Peer1
    cfg3_pkt = vibe_tb_mk_beat(vibe_tb_mk_flit(
        4'd3, 2'b00, 4'd1, 16'h1001, 16'h0005, vibe_tb_plen_nflit(3),
        16'h0000, 8'h00, 3'd0, 8'd0));
    cfg3_pkt[319:288] = 32'hA5A5_1234;
    send_p0(cfg3_pkt);

    cyc = 0;
    while (!got_p1_fwd && cyc < 4000) begin @(posedge clk_fab); cyc = cyc + 1; end
    if (!got_p1_fwd || irq_logic) begin
      $display("FAIL tc_top_e2e (CFG3 fwd P0->P1): got=%0b irq=%0b", got_p1_fwd, irq_logic);
      fail = 1;
    end

    // 2) Valid-ICRC CFG6 terminate & echo: Peer0 -> Port0 -> cna_ep -> Port0 -> Peer0
    cfg6_pkt = vibe_tb_mk_cfg6_beat(vibe_tb_mk_flit(
        4'd6, 2'b00, 4'd0, 16'h1001, 16'h2222, vibe_tb_plen_nflit(1),
        16'h0000, 8'h00, 3'd0, 8'h10));
    send_p0(cfg6_pkt);

    cyc = 0;
    while (!got_p0_cfg6 && cyc < 4000) begin @(posedge clk_fab); cyc = cyc + 1; end
    if (!got_p0_cfg6 || irq_logic) begin
      $display("FAIL tc_top_e2e (CFG6 valid echo): got=%0b irq=%0b", got_p0_cfg6, irq_logic);
      fail = 1;
    end

    // 3) Corrupted-ICRC CFG6 -> cna_ep drops (no echo) & pulses icrc_fail -> sticky irq_logic=1
    step3_active = 1'b1;
    bad_cfg6_pkt = cfg6_pkt ^ (512'hFF << 480);
    send_p0(bad_cfg6_pkt);

    cyc = 0;
    while (!irq_logic && cyc < 2500) begin @(posedge clk_fab); cyc = cyc + 1; end
    repeat (200) @(posedge clk_fab);
    if (!irq_logic || got_bad_echo) begin
      $display("FAIL tc_top_e2e (bad CFG6 ICRC): irq=%0b bad_echo=%0b", irq_logic, got_bad_echo);
      fail = 1;
    end else begin
      // Clear sticky irq_logic via static cfg_wr
      cfgw(VIBE_TB_CMD_NOPCLR, 16'd0, 32'd0);
      if (irq_logic) begin
        $display("FAIL tc_top_e2e (irq_clr): irq_logic did not clear");
        fail = 1;
      end
    end

    if (!fail) $display("PASS tc_top_e2e");
    $finish;
  end
endmodule
