// FS-0.2.6 / 0.2.7 / G7: credit return threshold 1024 is CELL (not flit).
// Official unit is cell; this instance does not convert 1024 into 1024×n flit.
// pending >= 1024 cell → bp_nw and force Crd_Ack.
// Filename is historical; the score is cell.
`timescale 1ns/1ps

module tc_credit_1024_flit_bp;
  `include "vibe_ub_params.vh"

  logic        clk, rst_n, port_rst, link_up;
  logic        consume_vld, is_cfg0, credit_ret;
  logic [7:0]  grain_n;
  logic [9:0]  consume_flits;
  logic [15:0] credit_ret_n, pending;
  logic        credit_low, force_crd_ack, bp_nw, proto_err, fc_ovf;
  integer      fail;

  initial clk = 0;
  always #1 clk = ~clk;

  initial begin
    if ($test$plusargs("DUMP") || $test$plusargs("VCD")) begin
      begin : dump_open
        reg [8*256-1:0] dump_fn;
        dump_fn = "credit_1024_flit.vcd";
        if ($value$plusargs("DUMPFILE=%s", dump_fn)) ;
        $dumpfile(dump_fn);
        $dumpvars(0, clk, rst_n, credit_ret, credit_ret_n, pending,
                  bp_nw, force_crd_ack, grain_n, consume_vld, consume_flits);
      end
    end
  end

  vibe_dll_credit u_crd (
    .clk(clk), .rst_n(rst_n), .port_rst(port_rst), .link_up(link_up),
    .grain_n(grain_n),
    .consume_vld(consume_vld), .consume_flits(consume_flits), .is_cfg0(is_cfg0),
    .credit_ret(credit_ret), .credit_ret_n(credit_ret_n),
    .crd_ack_sent(1'b0), .peer_crd_vld(1'b0), .peer_crd_cells(16'd0),
    .pending(pending), .credit_low(credit_low), .force_crd_ack(force_crd_ack),
    .bp_nw(bp_nw), .proto_err(proto_err), .fc_ovf(fc_ovf)
  );

  initial begin
    fail = 0;
    rst_n = 0; port_rst = 0; link_up = 1;
    grain_n = 8'd8; consume_vld = 0; consume_flits = 10'd0; is_cfg0 = 0;
    credit_ret = 0; credit_ret_n = 16'd0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);

    // 1023 cell: must NOT backpressure
    @(negedge clk);
    credit_ret = 1; credit_ret_n = 16'd1023;
    @(posedge clk);
    @(negedge clk);
    credit_ret = 0;
    @(posedge clk);
    if (pending !== 16'd1023) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : credit_ret_n=1023 cell (already cells, no ×n / no /n)");
      $display("  expected : pending==1023 cell (not 1023 flit, not ceil_div)");
      $display("  actual   : pending=%0d", pending);
      $display("  hier     : u_crd.pend");
      $display("  reproduce: make -C tb/vibe units");
      fail = 1;
    end
    if (bp_nw) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : pending=1023 cell");
      $display("  expected : bp_nw=0 (threshold is 1024 cell)");
      $display("  actual   : bp_nw=1");
      $display("  hier     : u_crd.bp_nw");
      fail = 1;
    end

    // +1 cell → 1024
    @(negedge clk);
    credit_ret = 1; credit_ret_n = 16'd1;
    @(posedge clk);
    @(negedge clk);
    credit_ret = 0;
    @(posedge clk);
    if (pending !== 16'd1024 || !bp_nw || !force_crd_ack) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : pending reaches 1024 cell via credit_ret_n (not ×n flit)");
      $display("  expected : pending=1024 cell bp_nw=1 force_crd_ack=1");
      $display("  actual   : pending=%0d bp=%0b ack=%0b", pending, bp_nw, force_crd_ack);
      $display("  hier     : u_crd.pend / bp_nw / force_crd_ack");
      $display("  reproduce: make -C tb/vibe units");
      fail = 1;
    end
    // Consume path: ceil_div by grain (cells, not G7 unit). grain=8, 8 flits → +1 cell.
    @(negedge clk);
    consume_vld = 1; consume_flits = 10'd8; is_cfg0 = 0;
    @(posedge clk);
    @(negedge clk);
    consume_vld = 0;
    @(posedge clk);
    if (u_crd.cells !== 16'd1) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : consume 8 flits grain=8");
      $display("  expected : cells=1 (ceil_div, not G7 pending unit)");
      $display("  actual   : cells=%0d pending=%0d", u_crd.cells, pending);
      fail = 1;
    end
    // grain_n=0 → ceil_div=0
    grain_n = 8'd0;
    @(negedge clk);
    consume_vld = 1; consume_flits = 10'd16;
    @(posedge clk);
    @(negedge clk);
    consume_vld = 0; grain_n = 8'd8;
    @(posedge clk);
    if (u_crd.cells !== 16'd1) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : grain_n=0 consume");
      $display("  expected : cells unchanged (ceil_div=0)");
      $display("  actual   : %0d", u_crd.cells);
      fail = 1;
    end
    // port_rst clears
    @(negedge clk);
    port_rst = 1;
    @(posedge clk);
    @(negedge clk);
    port_rst = 0;
    @(posedge clk);
    if (pending !== 16'd0) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : port_rst");
      $display("  expected : pending=0");
      $display("  actual   : %0d", pending);
      fail = 1;
    end
    // !link_up clears
    @(negedge clk);
    credit_ret = 1; credit_ret_n = 16'd3;
    @(posedge clk);
    @(negedge clk);
    credit_ret = 0; link_up = 0;
    @(posedge clk);
    @(posedge clk);
    if (pending !== 16'd0) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : link_up=0");
      $display("  expected : pending=0");
      $display("  actual   : %0d", pending);
      fail = 1;
    end
    link_up = 1;
    // 17-bit cells_sum > 65535 → fc_ovf (AS-0.1 flow-control overflow).
    // 65 × 1023 (grain=1) exceeds 16-bit cells without wrapping the compare.
    grain_n = 8'd1;
    begin : ovf
      integer k;
      for (k = 0; k < 70; k = k + 1) begin
        @(negedge clk);
        consume_vld = 1; consume_flits = 10'd1023; is_cfg0 = 0;
        @(posedge clk);
      end
    end
    @(negedge clk);
    consume_vld = 0;
    @(posedge clk);
    @(negedge clk);
    if (!fc_ovf) begin
      $display("FAIL tc_credit_1024_flit_bp");
      $display("  stimulus : 70×1023 flit consume grain=1 after cells=0");
      $display("  expected : fc_ovf (17-bit cells_sum > 65535)");
      $display("  actual   : 0 cells=%0d", u_crd.cells);
      $display("  hier     : u_crd.cells_sum / fc_ovf");
      $display("  reproduce: make -C tb/vibe units");
      fail = 1;
    end
    // Second hit: deposit cells=FFFF + one consume (force; --public-flat-rw on --cc)
    force u_crd.cells = 16'hFFFF;
    @(negedge clk);
    consume_vld = 1; consume_flits = 10'd1023; grain_n = 8'd1; is_cfg0 = 0;
    @(posedge clk);
    consume_vld = 0;
    release u_crd.cells;
    @(posedge clk);
    if (!fail) $display("PASS tc_credit_1024_flit_bp");
    $finish;
  end
endmodule
