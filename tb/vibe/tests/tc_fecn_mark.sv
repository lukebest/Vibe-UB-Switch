// FECN rewrite only if CCI.Mode 100/010 and local cong worse. Not CAQM.
`timescale 1ns/1ps
module tc_fecn_mark;
  logic [15:0] cci_in, cci_out;
  logic [5:0] voq_occ;
  logic marked;
  integer fail;
  vibe_fecn_mark #(.FECN_WM(24)) u_f (
    .cci_in(cci_in), .voq_occ(voq_occ), .cci_out(cci_out), .marked(marked)
  );
  initial begin
    fail = 0;
    cci_in = 16'd0; voq_occ = 6'd0;
    #1;
    if (marked) begin
      $display("FAIL tc_fecn_mark");
      $display("  stimulus : empty VOQ mode 0");
      $display("  expected : not marked");
      fail = 1;
    end
    // mode 3'b100, fecn light 01, occ>=24
    cci_in = {3'b100, 11'd0, 2'b01};
    voq_occ = 6'd24;
    #1;
    if (!marked) begin
      $display("FAIL tc_fecn_mark");
      $display("  stimulus : Mode=100 FECN=01 occ=24");
      $display("  expected : marked (local worse)");
      $display("  actual   : marked=0 cci_out=%h", cci_out);
      fail = 1;
    end
    // mode 010 also markable
    cci_in = {3'b010, 11'd0, 2'b01};
    voq_occ = 6'd24;
    #1;
    if (!marked) begin
      $display("FAIL tc_fecn_mark");
      $display("  stimulus : Mode=010 FECN=01 occ=24");
      $display("  expected : marked");
      $display("  actual   : 0");
      fail = 1;
    end
    // FECN=00 unmarkable
    cci_in = {3'b100, 11'd0, 2'b00};
    #1;
    if (marked) begin
      $display("FAIL tc_fecn_mark");
      $display("  stimulus : FECN=00");
      $display("  expected : not marked");
      fail = 1;
    end
    // already severe: local_lvl==fecn, not worse
    cci_in = {3'b100, 11'd0, 2'b11};
    #1;
    if (marked) begin
      $display("FAIL tc_fecn_mark");
      $display("  stimulus : FECN=11 already severe");
      $display("  expected : not marked (not worse)");
      fail = 1;
    end
    // not markable mode
    cci_in = {3'b000, 11'd0, 2'b01};
    #1;
    if (marked) begin
      $display("FAIL tc_fecn_mark");
      $display("  stimulus : Mode=000");
      $display("  expected : not marked");
      fail = 1;
    end
    // Mode=100, LoC(bit12)=1, CCI[11:2]=10'h2A5, FECN=01 -> Mode=100, LoC=0, preserve [11:2], FECN=11
    cci_in = {3'b100, 1'b1, 10'h2A5, 2'b01};
    voq_occ = 6'd24;
    #1;
    if (!marked || cci_out !== {3'b100, 1'b0, 10'h2A5, 2'b11}) begin
      $display("FAIL tc_fecn_mark");
      $display("  stimulus : Mode=100 LoC=1 ts=2A5 FECN=01 occ=24");
      $display("  expected : marked=1 cci_out={100,0,2A5,11}");
      $display("  actual   : marked=%0b cci_out=%h", marked, cci_out);
      fail = 1;
    end
    if (!fail) $display("PASS tc_fecn_mark");
    $finish;
  end
endmodule
