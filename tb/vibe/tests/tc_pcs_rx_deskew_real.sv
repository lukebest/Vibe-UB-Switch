// Spec-driven PCS RX deskew test: 0-skew fast path, asymmetric 7-cycle skew
// alignment on AMCTL with no lane swap (U24), and >7 skew re-hunt.
`timescale 1ns/1ps
module tc_pcs_rx_deskew_real;
  logic         clk, rst_n, in_vld, am0, am1, am2, am3, out_vld, aligned;
  logic [159:0] in0, in1, in2, in3, out0, out1, out2, out3;
  integer       fail, t;

  initial clk = 0;
  always #5 clk = ~clk;

  vibe_pcs_rx_deskew u_d (
    .clk(clk), .rst_n(rst_n),
    .in0(in0), .in1(in1), .in2(in2), .in3(in3), .in_vld(in_vld),
    .am0(am0), .am1(am1), .am2(am2), .am3(am3),
    .out0(out0), .out1(out1), .out2(out2), .out3(out3),
    .out_vld(out_vld), .aligned(aligned)
  );

  function automatic [159:0] mk_frame;
    input integer lane;
    input integer seq;
    begin
      mk_frame = {lane[31:0], 96'h0, seq[31:0]};
    end
  endfunction

  task automatic reset_dut;
    begin
      rst_n = 0; in_vld = 0;
      am0 = 0; am1 = 0; am2 = 0; am3 = 0;
      in0 = 0; in1 = 0; in2 = 0; in3 = 0;
      repeat (3) @(posedge clk);
      rst_n = 1;
      @(posedge clk);
    end
  endtask

  initial begin
    fail = 0;

    // 1) 0-skew: simultaneous AMCTL aligns immediately with 0 delay and no lane swap
    reset_dut();
    @(negedge clk);
    in_vld = 1;
    am0 = 1; am1 = 1; am2 = 1; am3 = 1;
    in0 = mk_frame(0, 1); in1 = mk_frame(1, 1); in2 = mk_frame(2, 1); in3 = mk_frame(3, 1);
    @(posedge clk);
    @(negedge clk);
    am0 = 0; am1 = 0; am2 = 0; am3 = 0;
    in0 = mk_frame(0, 2); in1 = mk_frame(1, 2); in2 = mk_frame(2, 2); in3 = mk_frame(3, 2);
    #1;
    if (!aligned || !out_vld ||
        out0 !== mk_frame(0, 2) || out1 !== mk_frame(1, 2) ||
        out2 !== mk_frame(2, 2) || out3 !== mk_frame(3, 2)) begin
      $display("FAIL tc_pcs_rx_deskew_real (0-skew): al=%0b ov=%0b out0=%h out3=%h",
               aligned, out_vld, out0, out3);
      fail = 1;
    end

    // 2) Asymmetric skews (0, 2, 5, 7) up to 7 beats max (AM at seq=10 per lane)
    reset_dut();
    for (t = 0; t < 24; t = t + 1) begin
      @(negedge clk);
      in_vld = 1;
      am0 = (t == 10);
      am1 = (t == 12);
      am2 = (t == 15);
      am3 = (t == 17);
      in0 = (t >= 0) ? mk_frame(0, t)     : 160'd0;
      in1 = (t >= 2) ? mk_frame(1, t - 2) : 160'd0;
      in2 = (t >= 5) ? mk_frame(2, t - 5) : 160'd0;
      in3 = (t >= 7) ? mk_frame(3, t - 7) : 160'd0;
      #1;
      if (t >= 18) begin
        // After AM alignment at t=17 posedge, max skew is 7 beats -> aligned seq = t - 7
        if (!aligned) begin
          $display("FAIL tc_pcs_rx_deskew_real (skew 0,2,5,7): lost aligned at t=%0d", t);
          fail = 1;
        end
        if (!out_vld ||
            out0 !== mk_frame(0, t - 7) || out1 !== mk_frame(1, t - 7) ||
            out2 !== mk_frame(2, t - 7) || out3 !== mk_frame(3, t - 7)) begin
          $display("FAIL tc_pcs_rx_deskew_real (skew 0,2,5,7) t=%0d: out=%h/%h/%h/%h",
                   t, out0[31:0], out1[31:0], out2[31:0], out3[31:0]);
          fail = 1;
        end
      end
      @(posedge clk);
    end

    // 3) Skew > 7 beats (lane 0 AM at t=2, lane 3 AM at t=11 -> skew=9 > 7 -> re-hunt)
    reset_dut();
    for (t = 0; t < 15; t = t + 1) begin
      @(negedge clk);
      in_vld = 1;
      am0 = (t == 2);
      am1 = (t == 3);
      am2 = (t == 4);
      am3 = (t == 11);
      @(posedge clk);
    end
    #1;
    if (aligned) begin
      $display("FAIL tc_pcs_rx_deskew_real (skew>7): expected aligned=0 after re-hunt");
      fail = 1;
    end

    if (!fail) $display("PASS tc_pcs_rx_deskew_real");
    $finish;
  end
endmodule
