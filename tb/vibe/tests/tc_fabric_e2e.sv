// Spec-driven end-to-end fabric test (NO force statements):
// 1) Multi-VL routing (VL=0, 3, 7, 15).
// 2) Multi-port drop_down_cnt summation across ports 0..3.
// 3) 4-tuple {CFG, src, dest, VL} flow sticky hash & spread.
// 4) Live FECN marking on congested VOQ preserving CCI[11:2] and LoC=0.
// 5) Whole multi-beat VOQ deadlock drop with zero orphan tail beat leak.
`timescale 1ns/1ps
module tc_fabric_e2e;
  `include "vibe_tb_defs.svh"

  logic         clk, rst_n, device_rst, rt_wr_en, drop_g1, cna_written, irq_rt;
  logic [3:0]   status_up, default_bm, nw_fab_vld, nw_fab_ready, fab_nw_vld, fab_nw_ready;
  logic [3:0]   len_err, deadlock_drop, fab_mgmt_cfg6_hit;
  logic [15:0]  rt_wr_idx, cna;
  logic [31:0]  rt_wr_data, rt_shortest_unimpl, drop_down_cnt;
  logic [511:0] nw_fab_data [0:3];
  wire  [511:0] fab_nw_data [0:3];
  wire  [511:0] fab_mgmt_cfg6_data [0:3];
  integer       fail, p, t;

  initial clk = 0;
  always #1 clk = ~clk;

  vibe_fabric u_fab (
    .clk(clk), .rst_n(rst_n), .device_rst(device_rst),
    .status_up(status_up), .default_bm(default_bm),
    .rt_wr_en(rt_wr_en), .rt_wr_idx(rt_wr_idx), .rt_wr_data(rt_wr_data),
    .nw_fab_data(nw_fab_data), .nw_fab_vld(nw_fab_vld), .nw_fab_ready(nw_fab_ready),
    .fab_nw_data(fab_nw_data), .fab_nw_vld(fab_nw_vld), .fab_nw_ready(fab_nw_ready),
    .len_err(len_err), .drop_g1(drop_g1),
    .rt_shortest_unimpl(rt_shortest_unimpl), .drop_down_cnt(drop_down_cnt),
    .deadlock_drop(deadlock_drop), .irq_rt(irq_rt),
    .cna(cna), .cna_written(cna_written),
    .fab_mgmt_cfg6_hit(fab_mgmt_cfg6_hit), .fab_mgmt_cfg6_data(fab_mgmt_cfg6_data)
  );

  task automatic wr_route;
    input [15:0] idx;
    input [3:0]  bm;
    begin
      @(negedge clk);
      rt_wr_en = 1; rt_wr_idx = idx; rt_wr_data = {28'd0, bm};
      @(posedge clk);
      @(negedge clk);
      rt_wr_en = 0;
    end
  endtask

  task automatic send1;
    input integer port;
    input [511:0] beat;
    begin
      @(negedge clk);
      while (!nw_fab_ready[port]) @(posedge clk);
      nw_fab_data[port] = beat;
      nw_fab_vld[port]  = 1'b1;
      @(posedge clk);
      @(negedge clk);
      nw_fab_vld[port]  = 1'b0;
    end
  endtask

  integer egr_cnt [0:3];
  logic [511:0] last_egr [0:3];
  logic [3:0]   dl_seen;
  always @(posedge clk) begin
    if (!rst_n) begin
      for (p = 0; p < 4; p = p + 1) egr_cnt[p] <= 0;
      dl_seen <= 4'd0;
    end else begin
      for (p = 0; p < 4; p = p + 1) begin
        if (fab_nw_vld[p] && fab_nw_ready[p]) begin
          egr_cnt[p]  <= egr_cnt[p] + 1;
          last_egr[p] <= fab_nw_data[p];
        end
        if (deadlock_drop[p]) dl_seen[p] <= 1'b1;
      end
    end
  end

  integer i, saw_vls;
  logic [3:0] vls_arr [0:3];
  logic [511:0] b_fecn, pkt_a, pkt_b;
  integer first_port, spread_mask;

  initial begin
    fail = 0;
    rst_n = 0; device_rst = 0; rt_wr_en = 0; rt_wr_idx = 0; rt_wr_data = 0;
    status_up = 4'b1111; default_bm = 4'b0000;
    nw_fab_vld = 0; fab_nw_ready = 4'b1111;
    cna = 16'h9999; cna_written = 0;
    for (p = 0; p < 4; p = p + 1) nw_fab_data[p] = 512'd0;
    repeat (4) @(posedge clk);
    rst_n = 1;
    @(posedge clk);

    wr_route(16'h0001, 4'b0001); // dest 1 -> port 0
    wr_route(16'h0002, 4'b0010); // dest 2 -> port 1
    wr_route(16'h000A, 4'b1111); // dest A -> all 4 ports

    // 1) Multi-VL routing (VL = 0, 3, 7, 15) on port 1 -> port 0
    vls_arr[0] = 4'd0; vls_arr[1] = 4'd3; vls_arr[2] = 4'd7; vls_arr[3] = 4'd15;
    saw_vls = 0;
    for (i = 0; i < 4; i = i + 1) begin
      pkt_a = vibe_tb_mk_beat(vibe_tb_mk_flit(
          4'd3, 2'b00, vls_arr[i], 16'h0010, 16'h0001, vibe_tb_plen_nflit(1),
          16'd0, 8'd0, 3'd0, 8'd0));
      pkt_a[319:288] = i[31:0];
      send1(1, pkt_a);
      t = 0;
      while (!(fab_nw_vld[0] && fab_nw_data[0] === pkt_a) && t < 30) begin
        @(posedge clk); t = t + 1;
      end
      if (t < 30) saw_vls = saw_vls + 1;
    end
    if (saw_vls != 4) begin
      $display("FAIL tc_fabric_e2e (multi-VL): saw_vls=%0d", saw_vls);
      fail = 1;
    end
    repeat (4) @(posedge clk);

    // 2) Multi-port drop_down_cnt: bring down port 0 (bitmap=0001, default=0001) & inject on all 4 ports
    status_up = 4'b1110;
    @(negedge clk);
    for (p = 0; p < 4; p = p + 1) begin
      nw_fab_data[p] = vibe_tb_mk_beat(vibe_tb_mk_flit(
          4'd3, 2'b00, 4'd0, 16'(p + 1), 16'h0001, vibe_tb_plen_nflit(1),
          16'd0, 8'd0, 3'd0, 8'd0));
      nw_fab_vld[p] = 1'b1;
    end
    @(posedge clk);
    @(negedge clk);
    nw_fab_vld = 4'b0000;
    repeat (10) @(posedge clk);
    if (drop_down_cnt !== 32'd4) begin
      $display("FAIL tc_fabric_e2e (drop_down_cnt): got %0d expected 4", drop_down_cnt);
      fail = 1;
    end
    status_up = 4'b1111;
    repeat (2) @(posedge clk);

    // 3) 4-tuple flow sticky hash (dest A -> 4'b1111)
    first_port = -1;
    for (i = 0; i < 3; i = i + 1) begin
      @(negedge clk);
      for (p = 0; p < 4; p = p + 1) egr_cnt[p] = 0;
      pkt_a = vibe_tb_mk_beat(vibe_tb_mk_flit(
          4'd3, 2'b00, 4'd2, 16'h0101, 16'h000A, vibe_tb_plen_nflit(1),
          16'd0, 8'd0, 3'd0, 8'd0));
      nw_fab_data[0] = pkt_a; nw_fab_vld[0] = 1'b1;
      @(posedge clk); @(negedge clk); nw_fab_vld[0] = 1'b0;
      repeat (12) @(posedge clk);
      for (p = 0; p < 4; p = p + 1) begin
        if (egr_cnt[p] == 1) begin
          if (first_port == -1) first_port = p;
          else if (first_port != p) begin
            $display("FAIL tc_fabric_e2e (sticky flow): moved from %0d to %0d", first_port, p);
            fail = 1;
          end
        end
      end
    end
    spread_mask = 0;
    for (i = 0; i < 12; i = i + 1) begin
      @(negedge clk);
      for (p = 0; p < 4; p = p + 1) egr_cnt[p] = 0;
      pkt_b = vibe_tb_mk_beat(vibe_tb_mk_flit(
          4'd3, 2'b00, i[3:0], 16'(16'h0200 + i * 17), 16'h000A, vibe_tb_plen_nflit(1),
          16'd0, 8'd0, 3'd0, 8'd0));
      nw_fab_data[0] = pkt_b; nw_fab_vld[0] = 1'b1;
      @(posedge clk); @(negedge clk); nw_fab_vld[0] = 1'b0;
      repeat (10) @(posedge clk);
      for (p = 0; p < 4; p = p + 1) if (egr_cnt[p] > 0) spread_mask = spread_mask | (1 << p);
    end
    if (first_port == -1 || spread_mask == (1 << first_port)) begin
      $display("FAIL tc_fabric_e2e (4-tuple spread): first=%0d mask=%04b", first_port, spread_mask[3:0]);
      fail = 1;
    end

    // 4) Live FECN marking on congested VOQ (port 0, VL=2, occ >= 24)
    fab_nw_ready[0] = 1'b0;
    // First queued packet has markable CCI (Mode=100, LoC=1, ts=155, FECN=01)
    pkt_a = vibe_tb_mk_beat(vibe_tb_mk_flit(
        4'd3, 2'b00, 4'd2, 16'h0055, 16'h0001, vibe_tb_plen_nflit(1),
        {3'b100, 1'b1, 10'h155, 2'b01}, 8'd0, 3'd0, 8'd0));
    send1(2, pkt_a);
    // Queue 25 more beats into VOQ0 VL=2 so occ_rd == 26 >= 24 when pkt_a pops
    for (i = 0; i < 25; i = i + 1) begin
      send1(2, vibe_tb_mk_beat(vibe_tb_mk_flit(
          4'd3, 2'b00, 4'd2, 16'h0056, 16'h0001, vibe_tb_plen_nflit(1),
          16'd0, 8'd0, 3'd0, 8'd0)));
    end
    repeat (12) @(posedge clk);
    if (!fab_nw_vld[0]) begin
      $display("FAIL tc_fabric_e2e (FECN prep): fab_nw_vld[0]=0");
      fail = 1;
    end else begin
      b_fecn = fab_nw_data[0];
      if (b_fecn[431:416] !== {3'b100, 1'b0, 10'h155, 2'b11}) begin
        $display("FAIL tc_fabric_e2e (FECN live): cci=%h expected={100,0,155,11}=%h",
                 b_fecn[431:416], {3'b100, 1'b0, 10'h155, 2'b11});
        fail = 1;
      end
    end
    // Drain VOQ0 completely well under 1250 cycles
    @(negedge clk);
    fab_nw_ready[0] = 1'b1;
    repeat (40) @(posedge clk);

    // 5) Whole multi-beat VOQ deadlock drop (no orphan tail leak)
    fab_nw_ready[1] = 1'b0;
    @(negedge clk);
    nw_fab_data[3] = vibe_tb_mk_beat(vibe_tb_mk_flit(
        4'd3, 2'b00, 4'd4, 16'h0077, 16'h0002, vibe_tb_plen_nflit(5),
        16'd0, 8'd0, 3'd0, 8'd0));
    nw_fab_vld[3] = 1'b1;
    @(posedge clk);
    @(negedge clk);
    nw_fab_data[3] = 512'hDEAD_BEEF_CAFE_0001;
    @(posedge clk);
    @(negedge clk);
    nw_fab_vld[3] = 1'b0;

    t = 0;
    while (!deadlock_drop[1] && t < (VIBE_US_CYC + 100)) begin
      @(posedge clk); t = t + 1;
    end
    if (!deadlock_drop[1]) begin
      $display("FAIL tc_fabric_e2e (deadlock): no deadlock_drop[1] within %0d cyc", VIBE_US_CYC + 100);
      fail = 1;
    end
    repeat (5) @(posedge clk);
    @(negedge clk);
    egr_cnt[1] = 0;
    fab_nw_ready[1] = 1'b1;
    repeat (20) @(posedge clk);
    if (egr_cnt[1] != 0) begin
      $display("FAIL tc_fabric_e2e (deadlock orphan): leaked %0d beats on port 1", egr_cnt[1]);
      fail = 1;
    end
    // Subsequent packet to port 1 still delivers cleanly
    pkt_b = vibe_tb_mk_beat(vibe_tb_mk_flit(
        4'd3, 2'b00, 4'd4, 16'h0078, 16'h0002, vibe_tb_plen_nflit(1),
        16'd0, 8'd0, 3'd0, 8'd0));
    send1(3, pkt_b);
    t = 0;
    while (!(fab_nw_vld[1] && fab_nw_data[1] === pkt_b) && t < 30) begin
      @(posedge clk); t = t + 1;
    end
    if (t >= 30) begin
      $display("FAIL tc_fabric_e2e (post-deadlock): normal pkt stalled");
      fail = 1;
    end

    if (!fail) $display("PASS tc_fabric_e2e");
    $finish;
  end
endmodule
