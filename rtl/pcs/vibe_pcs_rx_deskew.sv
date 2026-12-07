// AS-0.1 §6: deskew on AMCTL. Factory physical=logical; no lane swap (U24).
module vibe_pcs_rx_deskew (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [159:0] in0,
  input  logic [159:0] in1,
  input  logic [159:0] in2,
  input  logic [159:0] in3,
  input  logic         in_vld,
  input  logic         am0,
  input  logic         am1,
  input  logic         am2,
  input  logic         am3,
  output logic [159:0] out0,
  output logic [159:0] out1,
  output logic [159:0] out2,
  output logic [159:0] out3,
  output logic         out_vld,
  output logic         aligned
);
  logic [159:0] f0[0:7];
  logic [159:0] f1[0:7];
  logic [159:0] f2[0:7];
  logic [159:0] f3[0:7];
  logic [7:0]   am_f0, am_f1, am_f2, am_f3;
  logic [2:0]   wptr;
  logic [2:0]   a0, a1, a2, a3, a_first;
  logic [2:0]   d0, d1, d2, d3;
  logic         saw0, saw1, saw2, saw3, saw_any;
  logic         am0_r, am1_r, am2_r, am3_r;
  logic         aligned_q;

  wire s0_e = am0 && !am0_r;
  wire s1_e = am1 && !am1_r;
  wire s2_e = am2 && !am2_r;
  wire s3_e = am3 && !am3_r;
  wire saw0_n = saw0 | s0_e;
  wire saw1_n = saw1 | s1_e;
  wire saw2_n = saw2 | s2_e;
  wire saw3_n = saw3 | s3_e;
  wire [2:0] a0_n = s0_e ? wptr : a0;
  wire [2:0] a1_n = s1_e ? wptr : a1;
  wire [2:0] a2_n = s2_e ? wptr : a2;
  wire [2:0] a3_n = s3_e ? wptr : a3;
  wire all_saw_n  = saw0_n & saw1_n & saw2_n & saw3_n;

  assign aligned = aligned_q;

  wire [2:0] r0 = wptr - d0;
  wire [2:0] r1 = wptr - d1;
  wire [2:0] r2 = wptr - d2;
  wire [2:0] r3 = wptr - d3;

  wire oam0 = (!aligned_q || (d0 == 3'd0)) ? am0 : am_f0[r0];
  wire oam1 = (!aligned_q || (d1 == 3'd0)) ? am1 : am_f1[r1];
  wire oam2 = (!aligned_q || (d2 == 3'd0)) ? am2 : am_f2[r2];
  wire oam3 = (!aligned_q || (d3 == 3'd0)) ? am3 : am_f3[r3];

  assign out0 = (!aligned_q || (d0 == 3'd0)) ? in0 : f0[r0];
  assign out1 = (!aligned_q || (d1 == 3'd0)) ? in1 : f1[r1];
  assign out2 = (!aligned_q || (d2 == 3'd0)) ? in2 : f2[r2];
  assign out3 = (!aligned_q || (d3 == 3'd0)) ? in3 : f3[r3];
  assign out_vld = in_vld && !(oam0 | oam1 | oam2 | oam3);

  integer k;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wptr <= 3'd0;
      a0 <= 3'd0; a1 <= 3'd0; a2 <= 3'd0; a3 <= 3'd0; a_first <= 3'd0;
      d0 <= 3'd0; d1 <= 3'd0; d2 <= 3'd0; d3 <= 3'd0;
      saw0 <= 1'b0; saw1 <= 1'b0; saw2 <= 1'b0; saw3 <= 1'b0; saw_any <= 1'b0;
      am0_r <= 1'b0; am1_r <= 1'b0; am2_r <= 1'b0; am3_r <= 1'b0;
      am_f0 <= 8'd0; am_f1 <= 8'd0; am_f2 <= 8'd0; am_f3 <= 8'd0;
      aligned_q <= 1'b0;
      for (k = 0; k < 8; k = k + 1) begin
        f0[k] <= 160'd0; f1[k] <= 160'd0; f2[k] <= 160'd0; f3[k] <= 160'd0;
      end
    end else if (in_vld) begin
      f0[wptr]    <= in0;
      f1[wptr]    <= in1;
      f2[wptr]    <= in2;
      f3[wptr]    <= in3;
      am_f0[wptr] <= am0;
      am_f1[wptr] <= am1;
      am_f2[wptr] <= am2;
      am_f3[wptr] <= am3;
      am0_r <= am0; am1_r <= am1; am2_r <= am2; am3_r <= am3;
      wptr  <= wptr + 3'd1;

      if (!aligned_q) begin
        if (s0_e && !saw0) begin a0 <= wptr; saw0 <= 1'b1; end
        if (s1_e && !saw1) begin a1 <= wptr; saw1 <= 1'b1; end
        if (s2_e && !saw2) begin a2 <= wptr; saw2 <= 1'b1; end
        if (s3_e && !saw3) begin a3 <= wptr; saw3 <= 1'b1; end
        if (!saw_any && (s0_e || s1_e || s2_e || s3_e)) begin
          saw_any <= 1'b1;
          a_first <= wptr;
        end
        if (all_saw_n) begin
          d0 <= wptr - a0_n;
          d1 <= wptr - a1_n;
          d2 <= wptr - a2_n;
          d3 <= wptr - a3_n;
          aligned_q <= 1'b1;
        end else if (saw_any && ((wptr - a_first) == 3'd7)) begin
          // Re-hunt if skew exceeded 7 beats before all 4 lanes saw AMCTL
          saw0 <= 1'b0; saw1 <= 1'b0; saw2 <= 1'b0; saw3 <= 1'b0;
          saw_any <= 1'b0;
        end
      end
    end
  end
endmodule
