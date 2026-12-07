// vibe_mgmt wrapper: cfg + cna_ep + irq + rst (AS-0.1 §4/§10).
`timescale 1ns/1ps
module tc_mgmt;
  `include "vibe_tb_defs.svh"
  logic clk, rst_n, cfg_wr_vld, cfg_wr_ready, cna_written, rt_wr_en, device_rst, irq_logic;
  logic [3:0] cfg_wr_cmd;
  logic [15:0] cfg_wr_idx, cna, rt_wr_idx;
  logic [31:0] cfg_wr_data, rt_wr_data;
  logic [3:0] default_bm, port_rst, lmsm_go, fab_mgmt_cfg6_hit, mgmt_fab_cfg6_consume, mgmt_nw_vld, mgmt_nw_ready;
  logic [3:0] rx_ovf, fc_ovf, proto_err, retry_error, len_err, deadlock_drop, afifo_ovf;
  logic drop_g1;
  logic [511:0] fab_mgmt_cfg6_data [0:3];
  wire  [511:0] mgmt_nw_data [0:3];
  integer fail, p;
  initial clk = 0;
  always #1 clk = ~clk;
  vibe_mgmt u_m (
    .clk(clk), .rst_n(rst_n),
    .cfg_wr_vld(cfg_wr_vld), .cfg_wr_ready(cfg_wr_ready),
    .cfg_wr_cmd(cfg_wr_cmd), .cfg_wr_idx(cfg_wr_idx), .cfg_wr_data(cfg_wr_data),
    .cna(cna), .cna_written(cna_written), .default_bm(default_bm),
    .rt_wr_en(rt_wr_en), .rt_wr_idx(rt_wr_idx), .rt_wr_data(rt_wr_data),
    .port_rst(port_rst), .device_rst(device_rst), .lmsm_go(lmsm_go),
    .fab_mgmt_cfg6_hit(fab_mgmt_cfg6_hit), .fab_mgmt_cfg6_data(fab_mgmt_cfg6_data),
    .mgmt_fab_cfg6_consume(mgmt_fab_cfg6_consume), .mgmt_nw_data(mgmt_nw_data), .mgmt_nw_vld(mgmt_nw_vld),
    .mgmt_nw_ready(mgmt_nw_ready),
    .rx_ovf(rx_ovf), .fc_ovf(fc_ovf), .proto_err(proto_err),
    .retry_error(retry_error), .len_err(len_err), .deadlock_drop(deadlock_drop),
    .drop_g1(drop_g1), .afifo_ovf(afifo_ovf), .irq_logic(irq_logic)
  );
  initial begin
    fail = 0;
    rst_n = 0; cfg_wr_vld = 0; cfg_wr_cmd = 0; cfg_wr_idx = 0; cfg_wr_data = 0;
    fab_mgmt_cfg6_hit = 0; mgmt_nw_ready = 4'b1111;
    rx_ovf = 0; fc_ovf = 0; proto_err = 0; retry_error = 0;
    len_err = 0; deadlock_drop = 0; drop_g1 = 0; afifo_ovf = 0;
    for (p = 0; p < 4; p = p + 1) fab_mgmt_cfg6_data[p] = 512'd0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    @(posedge clk);
    if ($bits(u_m.cfg_wr_cmd) !== 4) begin
      $display("FAIL tc_mgmt");
      $display("  stimulus : reset");
      $display("  expected : cfg_wr_cmd[3:0] (4 bits)");
      $display("  actual   : width=%0d", $bits(u_m.cfg_wr_cmd));
      $display("  hier     : u_m.cfg_wr_cmd");
      fail = 1;
    end
    if (!cfg_wr_ready) begin
      $display("FAIL tc_mgmt");
      $display("  stimulus : reset");
      $display("  expected : cfg_wr_ready");
      fail = 1;
    end
    @(negedge clk);
    cfg_wr_cmd = 4'd0; cfg_wr_data = 32'h0000_1111; cfg_wr_vld = 1;
    @(posedge clk);
    @(negedge clk);
    cfg_wr_vld = 0;
    @(posedge clk);
    if (cna !== 16'h1111 || !cna_written) begin
      $display("FAIL tc_mgmt");
      $display("  stimulus : CNA write");
      $display("  expected : cna=1111 written");
      $display("  actual   : %h %0b", cna, cna_written);
      fail = 1;
    end
    @(negedge clk);
    drop_g1 = 1;
    @(posedge clk);
    @(negedge clk);
    if (!irq_logic) begin
      $display("FAIL tc_mgmt");
      $display("  stimulus : drop_g1");
      $display("  expected : irq_logic sticky");
      fail = 1;
    end
    @(negedge clk);
    fab_mgmt_cfg6_data[0] = vibe_tb_mk_cfg6_beat(vibe_tb_mk_flit(
        4'd6, 2'b00, 4'd0, 16'h2, 16'h1111, vibe_tb_plen_nflit(1),
        16'd0, 8'd0, 3'd0, 8'd0));
    fab_mgmt_cfg6_hit[0] = 1; #1;
    if (!mgmt_fab_cfg6_consume[0]) begin
      $display("FAIL tc_mgmt");
      $display("  stimulus : CFG6 本CNA");
      $display("  expected : consume");
      fail = 1;
    end
    @(posedge clk);
    @(negedge clk);
    fab_mgmt_cfg6_hit = 0;
    @(negedge clk);
    cfg_wr_cmd = 4'd3; cfg_wr_idx = 16'd0; cfg_wr_data = 32'd0; cfg_wr_vld = 1;
    @(posedge clk);
    @(negedge clk);
    cfg_wr_vld = 0;
    repeat (2) @(posedge clk);
    if (port_rst[0]) begin
      $display("FAIL tc_mgmt");
      $display("  stimulus : cfg_wr_cmd=4'h3 idx=0 data[0]=0");
      $display("  expected : port_rst[0]=0 (DUT must not reset)");
      $display("  actual   : port_rst=%04b", port_rst);
      $display("  hier     : u_m.port_rst / u_m.u_cfg.port_rst_rw1c");
      fail = 1;
    end
    @(negedge clk);
    cfg_wr_cmd = 4'd3; cfg_wr_idx = 16'd0; cfg_wr_data = 32'd1; cfg_wr_vld = 1;
    @(posedge clk);
    @(negedge clk);
    cfg_wr_vld = 0;
    repeat (2) @(posedge clk);
    if (!port_rst[0]) begin
      $display("FAIL tc_mgmt");
      $display("  stimulus : cfg_wr_cmd=4'h3 idx=0 data[0]=1");
      $display("  expected : port_rst[0]=1 (W1C)");
      $display("  actual   : port_rst=%04b", port_rst);
      $display("  hier     : u_m.port_rst / u_m.u_cfg.port_rst_rw1c");
      fail = 1;
    end
    if (!fail) $display("PASS tc_mgmt");
    $finish;
  end
endmodule
