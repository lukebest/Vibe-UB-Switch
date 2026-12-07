// Spec-driven closed-loop full-duplex DLL test (two vibe_dll peers A <-> B):
// 1) Credit conservation >150 packets (> INIT_CREDITS=128) via Crd_Ack return.
// 2) Single-bit BCRC-30 wire fault triggers Retry_Req -> Retry_Ack -> Replay recovery.
// 3) Multi-beat >80B packet (100B, VL=5) preserves VL and both beats.
`timescale 1ns/1ps
module tc_dll_closed_loop;
  `include "vibe_tb_defs.svh"

  logic clk, rst_n;
  integer fail;

  // Peer A signals
  logic [511:0] a_tx_d, a_rx_d;
  logic         a_tx_v, a_tx_r, a_rx_v, a_rx_r;
  logic [639:0] a_pcs_tx_d, a_cfg0_d;
  logic         a_pcs_tx_v, a_pcs_tx_r;
  logic         a_up, a_dis, a_ret, a_rerr, a_perr, a_fovf, a_rovf, a_cfg0_h;

  // Peer B signals
  logic [511:0] b_tx_d, b_rx_d;
  logic         b_tx_v, b_tx_r, b_rx_v, b_rx_r;
  logic [639:0] b_pcs_tx_d, b_cfg0_d, b_pcs_rx_d;
  logic         b_pcs_tx_v, b_pcs_tx_r, b_pcs_rx_v, b_pcs_rx_r;
  logic         b_up, b_dis, b_ret, b_rerr, b_perr, b_fovf, b_rovf, b_cfg0_h;

  logic         corrupt_next_a2b;
  logic [639:0] wire_a2b_d;
  logic         wire_a2b_v;

  assign wire_a2b_d = a_pcs_tx_d ^ (corrupt_next_a2b ? (640'd1 << 520) : 640'd0);
  assign wire_a2b_v = a_pcs_tx_v;
  assign b_pcs_rx_d = wire_a2b_d;
  assign b_pcs_rx_v = wire_a2b_v;
  assign a_pcs_tx_r = b_pcs_rx_r;

  vibe_dll #(.RETRY_WAIT_CYC(200)) u_a (
    .clk(clk), .rst_n(rst_n), .port_rst(1'b0), .device_rst(1'b0),
    .link_up(1'b1), .fec_fail(1'b0),
    .nw_dll_data(a_tx_d), .nw_dll_vld(a_tx_v), .nw_dll_ready(a_tx_r),
    .dll_nw_data(a_rx_d), .dll_nw_vld(a_rx_v), .dll_nw_ready(a_rx_r),
    .dll_pcs_data(a_pcs_tx_d), .dll_pcs_vld(a_pcs_tx_v), .dll_pcs_ready(a_pcs_tx_r),
    .pcs_dll_data(b_pcs_tx_d), .pcs_dll_vld(b_pcs_tx_v), .pcs_dll_ready(b_pcs_tx_r),
    .status_up(a_up), .disabled(a_dis), .retrain_req(a_ret),
    .retry_error(a_rerr), .proto_err(a_perr), .fc_ovf(a_fovf),
    .rx_ovf(a_rovf), .cfg0_hit(a_cfg0_h), .cfg0_data(a_cfg0_d)
  );

  vibe_dll #(.RETRY_WAIT_CYC(200)) u_b (
    .clk(clk), .rst_n(rst_n), .port_rst(1'b0), .device_rst(1'b0),
    .link_up(1'b1), .fec_fail(1'b0),
    .nw_dll_data(b_tx_d), .nw_dll_vld(b_tx_v), .nw_dll_ready(b_tx_r),
    .dll_nw_data(b_rx_d), .dll_nw_vld(b_rx_v), .dll_nw_ready(b_rx_r),
    .dll_pcs_data(b_pcs_tx_d), .dll_pcs_vld(b_pcs_tx_v), .dll_pcs_ready(b_pcs_tx_r),
    .pcs_dll_data(b_pcs_rx_d), .pcs_dll_vld(b_pcs_rx_v), .pcs_dll_ready(b_pcs_rx_r),
    .status_up(b_up), .disabled(b_dis), .retrain_req(b_ret),
    .retry_error(b_rerr), .proto_err(b_perr), .fc_ovf(b_fovf),
    .rx_ovf(b_rovf), .cfg0_hit(b_cfg0_h), .cfg0_data(b_cfg0_d)
  );

  initial clk = 0;
  always #1 clk = ~clk;

  integer rx_cnt, crd_ack_seen, retry_req_seen, retry_ack_seen;
  logic [511:0] rx_log [0:255];

  always @(posedge clk) begin
    if (rst_n) begin
      if (b_rx_v && b_rx_r) begin
        if (rx_cnt < 256)
          rx_log[rx_cnt] <= b_rx_d;
        rx_cnt <= rx_cnt + 1;
      end
      if (a_cfg0_h) begin
        if (a_cfg0_d[639-160+23 +: 1] !== 1'bx &&
            a_cfg0_d[480+23 -: 4] == 4'd2 && a_cfg0_d[480+19 -: 4] == 4'd4)
          crd_ack_seen <= crd_ack_seen + 1;
        if (a_cfg0_d[480+23 -: 4] == 4'd1 && a_cfg0_d[480+19 -: 4] == 4'd1)
          retry_req_seen <= retry_req_seen + 1;
      end
      if (b_cfg0_h) begin
        if (b_cfg0_d[480+23 -: 4] == 4'd1 && b_cfg0_d[480+19 -: 4] == 4'd2)
          retry_ack_seen <= retry_ack_seen + 1;
      end
    end
  end

  function automatic [511:0] mk_tag_pkt;
    input integer id;
    input [3:0] vl;
    input integer flits;
    logic [511:0] bt;
    begin
      bt = vibe_tb_mk_beat(vibe_tb_mk_flit(
          4'd3, 2'b00, vl, 16'(id + 1), 16'h0002, vibe_tb_plen_nflit(flits),
          16'h1122, 8'h33, 3'd0, 8'd0));
      bt[319:288] = id[31:0];
      mk_tag_pkt = bt;
    end
  endfunction

  task automatic send_a;
    input [511:0] beat;
    integer w;
    begin
      w = 0;
      @(negedge clk);
      while (!a_tx_r && w < 2000) begin @(posedge clk); w = w + 1; end
      if (!a_tx_r) begin
        $display("FAIL tc_dll_closed_loop: timeout waiting a_tx_r");
        fail = 1;
      end
      a_tx_d = beat;
      a_tx_v = 1'b1;
      @(posedge clk);
      @(negedge clk);
      a_tx_v = 1'b0;
    end
  endtask

  integer i, t;
  logic [511:0] exp_b0, exp_b1;

  initial begin
    fail = 0;
    rst_n = 0;
    a_tx_d = 0; a_tx_v = 0; a_rx_r = 1;
    b_tx_d = 0; b_tx_v = 0; b_rx_r = 1;
    corrupt_next_a2b = 0;
    rx_cnt = 0; crd_ack_seen = 0; retry_req_seen = 0; retry_ack_seen = 0;

    repeat (4) @(posedge clk);
    rst_n = 1;
    t = 0;
    while (!(a_up && b_up) && t < 40) begin @(posedge clk); t = t + 1; end
    if (!a_up || !b_up) begin
      $display("FAIL tc_dll_closed_loop: link did not reach status_up");
      $finish;
    end

    // 1) Credit conservation: 150 packets (> INIT_CREDITS=128)
    for (i = 0; i < 150; i = i + 1)
      send_a(mk_tag_pkt(i, 4'd0, 3));

    t = 0;
    while (rx_cnt < 150 && t < 1500) begin @(posedge clk); t = t + 1; end
    if (rx_cnt != 150 || crd_ack_seen == 0 || a_perr || b_perr || a_fovf || b_fovf || a_rerr || b_rerr) begin
      $display("FAIL tc_dll_closed_loop (credit loop): rx=%0d crd_ack=%0d err=%0b/%0b",
               rx_cnt, crd_ack_seen, a_perr | b_perr, a_fovf | b_fovf);
      fail = 1;
    end
    for (i = 0; i < 150; i = i + 1) begin
      if (rx_log[i] !== mk_tag_pkt(i, 4'd0, 3)) begin
        $display("FAIL tc_dll_closed_loop (pkt %0d data mismatch)", i);
        fail = 1;
      end
    end

    // 2) Inject single-bit BCRC error on beat 202 (P2 in P1, P2, P3) -> GBN Replay recovery
    rx_cnt = 0;
    send_a(mk_tag_pkt(201, 4'd1, 3));
    // Wait until P1 leaves A TX, then corrupt P2
    while (!a_pcs_tx_v || a_pcs_tx_d[480+11 -: 4] == 4'd0) @(posedge clk);
    @(negedge clk);
    corrupt_next_a2b = 1'b1;
    send_a(mk_tag_pkt(202, 4'd1, 3));
    // Wait for corrupted data beat transfer across A->B
    @(posedge clk);
    while (!(a_pcs_tx_v && a_pcs_tx_r && (a_pcs_tx_d[480+11 -: 4] != 4'd0))) @(posedge clk);
    @(negedge clk);
    corrupt_next_a2b = 1'b0;
    send_a(mk_tag_pkt(203, 4'd1, 3));

    t = 0;
    while (rx_cnt < 3 && t < 2000) begin @(posedge clk); t = t + 1; end
    if (rx_cnt != 3 || retry_req_seen == 0 || retry_ack_seen == 0 || a_rerr || b_rerr || a_perr || b_perr) begin
      $display("FAIL tc_dll_closed_loop (GBN replay): rx=%0d req=%0d ack=%0d err=%0b",
               rx_cnt, retry_req_seen, retry_ack_seen, a_rerr | b_rerr | a_perr | b_perr);
      fail = 1;
    end else begin
      if (rx_log[0] !== mk_tag_pkt(201, 4'd1, 3) ||
          rx_log[1] !== mk_tag_pkt(202, 4'd1, 3) ||
          rx_log[2] !== mk_tag_pkt(203, 4'd1, 3)) begin
        $display("FAIL tc_dll_closed_loop (GBN replay order/content): id0=%0d id1=%0d id2=%0d",
                 rx_log[0][319:288], rx_log[1][319:288], rx_log[2][319:288]);
        fail = 1;
      end
    end
    t = 0;
    while (u_a.u_rbuf.num_free !== 9'd256 && t < 200) begin @(posedge clk); t = t + 1; end
    if (u_a.u_rbuf.num_free !== 9'd256 ||
        u_a.u_rbuf.tail_ptr !== u_a.u_rbuf.rcv_ptr ||
        u_a.u_rbuf.tail_ptr !== u_a.u_rbuf.wr_ptr) begin
      $display("FAIL tc_dll_closed_loop (rbuf ptr sync): free=%0d tail=%0d rcv=%0d wr=%0d",
               u_a.u_rbuf.num_free, u_a.u_rbuf.tail_ptr,
               u_a.u_rbuf.rcv_ptr, u_a.u_rbuf.wr_ptr);
      fail = 1;
    end

    // 3) Multi-beat >80B packet (100B = 5 flits, VL=5)
    rx_cnt = 0;
    exp_b0 = mk_tag_pkt(300, 4'd5, 5);
    exp_b1 = {96'hDEAD_BEEF_1234_5678_9ABC_DEF0, 32'd0, 160'hCAFE_0001_2222_3333_4444_5555_6666_7777_8888_9999, 224'd0};
    send_a(exp_b0);
    send_a(exp_b1);
    t = 0;
    while (rx_cnt < 2 && t < 400) begin @(posedge clk); t = t + 1; end
    if (rx_cnt != 2 || rx_log[0] !== exp_b0 ||
        rx_log[1][511:416] !== exp_b1[511:416] ||
        rx_log[1][383:224] !== exp_b1[383:224]) begin
      $display("FAIL tc_dll_closed_loop (100B VL5): rx=%0d b0_ok=%0b b1_ok=%0b/%0b",
               rx_cnt, (rx_log[0] === exp_b0),
               (rx_log[1][511:416] === exp_b1[511:416]),
               (rx_log[1][383:224] === exp_b1[383:224]));
      fail = 1;
    end

    if (!fail) $display("PASS tc_dll_closed_loop");
    $finish;
  end
endmodule
