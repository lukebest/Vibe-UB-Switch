// Spec-driven port reset & device_rst test:
// 1) device_rst resets u_lmsm (drops link_up & status_up) and recovers on lmsm_go.
// 2) port_rst asserts symmetric fab_prst_n/txrst_n/rxrst_n reset & recovers.
// 3) lane0 loss (am_locked=4'b1110) tears down link_up.
`timescale 1ns/1ps
module tc_port_rst_device_rst;
  `include "vibe_tb_defs.svh"

  logic         clk_fab, txclk, rxclk, rst_n, port_rst, device_rst, lmsm_go;
  logic [511:0] pcs_pma_txdata, fab_nw_data, nw_fab_data, mgmt_nw_data;
  logic [639:0] cfg0_data;
  logic         fab_nw_vld, fab_nw_ready, nw_fab_vld, nw_fab_ready;
  logic         mgmt_nw_vld, mgmt_nw_ready, status_up, disabled;
  logic         retry_error, proto_err, fc_ovf, rx_ovf, afifo_ovf, cfg0_hit;
  integer       fail, i;

  initial clk_fab = 0;
  always #4 clk_fab = ~clk_fab;
  initial txclk = 0;
  always #1 txclk = ~txclk;
  assign rxclk = txclk;

  vibe_port u_p (
    .clk_fab(clk_fab), .rst_n(rst_n), .port_rst(port_rst),
    .device_rst(device_rst), .lmsm_go(lmsm_go),
    .txclk(txclk), .rxclk(rxclk),
    .pcs_pma_txdata(pcs_pma_txdata), .pma_pcs_rxdata(pcs_pma_txdata),
    .fab_nw_data(fab_nw_data), .fab_nw_vld(fab_nw_vld), .fab_nw_ready(fab_nw_ready),
    .nw_fab_data(nw_fab_data), .nw_fab_vld(nw_fab_vld), .nw_fab_ready(nw_fab_ready),
    .mgmt_nw_data(mgmt_nw_data), .mgmt_nw_vld(mgmt_nw_vld), .mgmt_nw_ready(mgmt_nw_ready),
    .status_up(status_up), .disabled(disabled),
    .retry_error(retry_error), .proto_err(proto_err),
    .fc_ovf(fc_ovf), .rx_ovf(rx_ovf), .afifo_ovf(afifo_ovf),
    .cfg0_hit(cfg0_hit), .cfg0_data(cfg0_data)
  );

  task automatic bring_up;
    input [8*32-1:0] phase;
    begin
      force u_p.u_lmsm.am_locked = 4'b1111;
      force u_p.u_lmsm.lid_bad   = 1'b0;
      @(negedge clk_fab);
      lmsm_go = 1'b1;
      @(posedge clk_fab);
      @(negedge clk_fab);
      lmsm_go = 1'b0;
      i = 0;
      while (!(u_p.link_ready && status_up) && i < 64) begin
        @(posedge clk_fab); i = i + 1;
      end
      if (!u_p.link_ready || !status_up) begin
        $display("FAIL tc_port_rst_device_rst (%0s): link did not come up", phase);
        fail = 1;
      end
    end
  endtask

  initial begin
    fail = 0;
    rst_n = 0; port_rst = 0; device_rst = 0; lmsm_go = 0;
    fab_nw_vld = 0; fab_nw_data = 0; nw_fab_ready = 1;
    mgmt_nw_vld = 0; mgmt_nw_data = 0;
    repeat (8) @(posedge clk_fab);
    rst_n = 1;
    repeat (6) @(posedge clk_fab);

    // 1) Bring link up, then assert device_rst
    bring_up("initial");
    @(negedge clk_fab);
    device_rst = 1'b1;
    repeat (6) @(posedge clk_fab);
    if (u_p.link_up || status_up || u_p.u_lmsm.st !== 5'd0) begin
      $display("FAIL tc_port_rst_device_rst (device_rst): link_up=%0b status_up=%0b st=%0d",
               u_p.link_up, status_up, u_p.u_lmsm.st);
      fail = 1;
    end
    @(negedge clk_fab);
    device_rst = 1'b0;
    repeat (4) @(posedge clk_fab);
    bring_up("post_device_rst");

    // 2) Assert port_rst -> symmetric reset across txrst_n, rxrst_n, fab_prst_n & recovery
    @(negedge clk_fab);
    port_rst = 1'b1;
    repeat (6) @(posedge clk_fab);
    if (u_p.fab_prst_n || u_p.txrst_n || u_p.rxrst_n || status_up) begin
      $display("FAIL tc_port_rst_device_rst (port_rst): fab=%0b tx=%0b rx=%0b up=%0b",
               u_p.fab_prst_n, u_p.txrst_n, u_p.rxrst_n, status_up);
      fail = 1;
    end
    @(negedge clk_fab);
    port_rst = 1'b0;
    repeat (6) @(posedge clk_fab);
    if (!u_p.fab_prst_n || !u_p.txrst_n || !u_p.rxrst_n) begin
      $display("FAIL tc_port_rst_device_rst (post_port_rst sync): fab=%0b tx=%0b rx=%0b",
               u_p.fab_prst_n, u_p.txrst_n, u_p.rxrst_n);
      fail = 1;
    end
    bring_up("post_port_rst");

    // 3) Lane 0 loss (am_locked[0]=0) tears down link
    force u_p.u_lmsm.am_locked = 4'b1110;
    repeat (12) @(posedge clk_fab);
    if (u_p.link_up || status_up) begin
      $display("FAIL tc_port_rst_device_rst (lane0 loss): link_up=%0b status_up=%0b",
               u_p.link_up, status_up);
      fail = 1;
    end
    release u_p.u_lmsm.am_locked;
    release u_p.u_lmsm.lid_bad;

    if (!fail) $display("PASS tc_port_rst_device_rst");
    $finish;
  end
endmodule
