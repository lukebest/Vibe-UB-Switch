// AS-0.1 §6: RS(128,120) decoder over GF(256) (0x11D).
// 0-error fast-path (0 extra cycles); 1..TMAX symbol errors corrected via
// BM + Chien + Forney + post-correction syndrome verify; >TMAX -> fec_fail.
module vibe_rs128_120_dec #(
  parameter int TMAX = 4
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         start,
  input  logic         in_vld,
  input  logic [7:0]   in_sym,
  output logic         in_ready,
  output logic         done,
  output logic         fec_fail,
  output logic [959:0] data_out
);
  `include "vibe_ub_fn.vh"

  localparam logic [2:0] ST_IDLE   = 3'd0;
  localparam logic [2:0] ST_RECV   = 3'd1;
  localparam logic [2:0] ST_BM     = 3'd2;
  localparam logic [2:0] ST_OMEGA  = 3'd3;
  localparam logic [2:0] ST_CHIEN  = 3'd4;
  localparam logic [2:0] ST_VERIFY = 3'd5;

  logic [2:0]    st;
  logic [7:0]    s0, s1, s2, s3, s4, s5, s6, s7;
  logic [7:0]    syn [0:7];
  logic [7:0]    cnt;
  logic [1023:0] cw;

  // BM / Chien / Forney state
  logic [7:0] C0, C1, C2, C3, C4;
  logic [7:0] B0, B1, B2, B3, B4;
  logic [3:0] L, m, bm_k;
  logic [7:0] b_val;
  logic [7:0] W0, W1, W2, W3;
  logic [7:0] p_base, xp, yp;
  logic [3:0] nroots;
  logic       bad_root;

  assign in_ready = (st == ST_RECV) && (cnt < 8'd128);

  function automatic [7:0] gf_mul2;
    input [7:0] a;
    begin
      gf_mul2 = a[7] ? {a[6:0], 1'b0} ^ 8'h1D : {a[6:0], 1'b0};
    end
  endfunction

  // Next syndromes (combo) so the last symbol is included before completion check.
  wire [7:0] ns0 = s0 ^ in_sym;
  wire [7:0] ns1 = gf_mul2(s1) ^ in_sym;
  wire [7:0] ns2 = vibe_gf256_mul(s2, 8'd4) ^ in_sym;
  wire [7:0] ns3 = vibe_gf256_mul(s3, 8'd8) ^ in_sym;
  wire [7:0] ns4 = vibe_gf256_mul(s4, 8'd16) ^ in_sym;
  wire [7:0] ns5 = vibe_gf256_mul(s5, 8'd32) ^ in_sym;
  wire [7:0] ns6 = vibe_gf256_mul(s6, 8'd64) ^ in_sym;
  wire [7:0] ns7 = vibe_gf256_mul(s7, 8'd128) ^ in_sym;

  // BM combinational step
  logic [7:0] bm_d, bm_coef;
  logic [7:0] bm_nC0, bm_nC1, bm_nC2, bm_nC3, bm_nC4;
  always @* begin
    bm_d = syn[bm_k[2:0]];
    if ((L >= 4'd1) && (bm_k >= 4'd1)) bm_d = bm_d ^ vibe_gf256_mul(C1, syn[bm_k[2:0] - 3'd1]);
    if ((L >= 4'd2) && (bm_k >= 4'd2)) bm_d = bm_d ^ vibe_gf256_mul(C2, syn[bm_k[2:0] - 3'd2]);
    if ((L >= 4'd3) && (bm_k >= 4'd3)) bm_d = bm_d ^ vibe_gf256_mul(C3, syn[bm_k[2:0] - 3'd3]);
    if ((L >= 4'd4) && (bm_k >= 4'd4)) bm_d = bm_d ^ vibe_gf256_mul(C4, syn[bm_k[2:0] - 3'd4]);
    bm_coef = vibe_gf256_mul(bm_d, vibe_gf256_inv(b_val));
    bm_nC0 = C0 ^ ((m == 4'd0) ? vibe_gf256_mul(bm_coef, B0) : 8'd0);
    bm_nC1 = C1 ^ ((m == 4'd0) ? vibe_gf256_mul(bm_coef, B1) :
                   (m == 4'd1) ? vibe_gf256_mul(bm_coef, B0) : 8'd0);
    bm_nC2 = C2 ^ ((m == 4'd0) ? vibe_gf256_mul(bm_coef, B2) :
                   (m == 4'd1) ? vibe_gf256_mul(bm_coef, B1) :
                   (m == 4'd2) ? vibe_gf256_mul(bm_coef, B0) : 8'd0);
    bm_nC3 = C3 ^ ((m == 4'd0) ? vibe_gf256_mul(bm_coef, B3) :
                   (m == 4'd1) ? vibe_gf256_mul(bm_coef, B2) :
                   (m == 4'd2) ? vibe_gf256_mul(bm_coef, B1) :
                   (m == 4'd3) ? vibe_gf256_mul(bm_coef, B0) : 8'd0);
    bm_nC4 = C4 ^ ((m == 4'd0) ? vibe_gf256_mul(bm_coef, B4) :
                   (m == 4'd1) ? vibe_gf256_mul(bm_coef, B3) :
                   (m == 4'd2) ? vibe_gf256_mul(bm_coef, B2) :
                   (m == 4'd3) ? vibe_gf256_mul(bm_coef, B1) :
                   (m == 4'd4) ? vibe_gf256_mul(bm_coef, B0) : 8'd0);
  end

  // 8-parallel Chien + Forney step over positions p_base .. p_base+7
  logic [63:0] ch_mask64;
  logic [7:0]  ch_es0, ch_es1, ch_es2, ch_es3, ch_es4, ch_es5, ch_es6, ch_es7;
  logic [3:0]  ch_hits;
  logic        ch_bad;
  logic [7:0]  ch_next_xp, ch_next_yp;
  integer      cg;
  always @* begin : chien_eval
    logic [7:0] cur_x, cur_y, y2, y3, y4, lam, lamp, omg, err;
    logic [7:0] e1, e2, e3, e4, e5, e6, e7;
    cur_x     = xp;
    cur_y     = yp;
    ch_mask64 = 64'd0;
    ch_es0    = 8'd0; ch_es1 = 8'd0; ch_es2 = 8'd0; ch_es3 = 8'd0;
    ch_es4    = 8'd0; ch_es5 = 8'd0; ch_es6 = 8'd0; ch_es7 = 8'd0;
    ch_hits   = 4'd0;
    ch_bad    = 1'b0;
    for (cg = 0; cg < 8; cg = cg + 1) begin
      y2   = vibe_gf256_mul(cur_y, cur_y);
      y3   = vibe_gf256_mul(y2, cur_y);
      y4   = vibe_gf256_mul(y2, y2);
      lam  = C0 ^ vibe_gf256_mul(C1, cur_y) ^ vibe_gf256_mul(C2, y2) ^
             vibe_gf256_mul(C3, y3) ^ vibe_gf256_mul(C4, y4);
      lamp = C1 ^ vibe_gf256_mul(C3, y2);
      omg  = W0 ^ vibe_gf256_mul(W1, cur_y) ^ vibe_gf256_mul(W2, y2) ^
             vibe_gf256_mul(W3, y3);
      err  = 8'd0;
      if (lam == 8'd0) begin
        ch_hits = ch_hits + 4'd1;
        if (lamp == 8'd0) begin
          ch_bad = 1'b1;
        end else begin
          err = vibe_gf256_mul(cur_x, vibe_gf256_mul(omg, vibe_gf256_inv(lamp)));
        end
      end
      ch_mask64[8*cg +: 8] = err;
      e1 = vibe_gf256_mul(err, cur_x);
      e2 = vibe_gf256_mul(e1,  cur_x);
      e3 = vibe_gf256_mul(e2,  cur_x);
      e4 = vibe_gf256_mul(e3,  cur_x);
      e5 = vibe_gf256_mul(e4,  cur_x);
      e6 = vibe_gf256_mul(e5,  cur_x);
      e7 = vibe_gf256_mul(e6,  cur_x);
      ch_es0 = ch_es0 ^ err;
      ch_es1 = ch_es1 ^ e1;
      ch_es2 = ch_es2 ^ e2;
      ch_es3 = ch_es3 ^ e3;
      ch_es4 = ch_es4 ^ e4;
      ch_es5 = ch_es5 ^ e5;
      ch_es6 = ch_es6 ^ e6;
      ch_es7 = ch_es7 ^ e7;
      cur_x = gf_mul2(cur_x);
      cur_y = vibe_gf256_mul(cur_y, 8'h8E);
    end
    ch_next_xp = cur_x;
    ch_next_yp = cur_y;
  end

  integer     si;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st       <= ST_IDLE;
      s0 <= 8'd0; s1 <= 8'd0; s2 <= 8'd0; s3 <= 8'd0;
      s4 <= 8'd0; s5 <= 8'd0; s6 <= 8'd0; s7 <= 8'd0;
      for (si = 0; si < 8; si = si + 1) syn[si] <= 8'd0;
      cnt      <= 8'd0;
      cw       <= 1024'd0;
      C0 <= 8'd1; C1 <= 8'd0; C2 <= 8'd0; C3 <= 8'd0; C4 <= 8'd0;
      B0 <= 8'd1; B1 <= 8'd0; B2 <= 8'd0; B3 <= 8'd0; B4 <= 8'd0;
      L <= 4'd0; m <= 4'd1; bm_k <= 4'd0; b_val <= 8'd1;
      W0 <= 8'd0; W1 <= 8'd0; W2 <= 8'd0; W3 <= 8'd0;
      p_base <= 8'd0; xp <= 8'd1; yp <= 8'd1;
      nroots <= 4'd0; bad_root <= 1'b0;
      done     <= 1'b0;
      fec_fail <= 1'b0;
      data_out <= 960'd0;
    end else begin
      done     <= 1'b0;
      fec_fail <= 1'b0;
      if (start) begin
        s0 <= 8'd0; s1 <= 8'd0; s2 <= 8'd0; s3 <= 8'd0;
        s4 <= 8'd0; s5 <= 8'd0; s6 <= 8'd0; s7 <= 8'd0;
        cnt      <= 8'd0;
        cw       <= 1024'd0;
        st       <= ST_RECV;
      end else begin
        case (st)
          ST_RECV: begin
            if (in_vld && in_ready) begin
              s0 <= ns0; s1 <= ns1; s2 <= ns2; s3 <= ns3;
              s4 <= ns4; s5 <= ns5; s6 <= ns6; s7 <= ns7;
              cw <= {cw[1015:0], in_sym};
              if (cnt == 8'd127) begin
                if ({ns0, ns1, ns2, ns3, ns4, ns5, ns6, ns7} == 64'd0) begin
                  st       <= ST_IDLE;
                  done     <= 1'b1;
                  fec_fail <= 1'b0;
                  data_out <= cw[1015:56];
                end else if (TMAX == 0) begin
                  st       <= ST_IDLE;
                  done     <= 1'b1;
                  fec_fail <= 1'b1;
                end else begin
                  syn[0] <= ns0; syn[1] <= ns1; syn[2] <= ns2; syn[3] <= ns3;
                  syn[4] <= ns4; syn[5] <= ns5; syn[6] <= ns6; syn[7] <= ns7;
                  C0 <= 8'd1; C1 <= 8'd0; C2 <= 8'd0; C3 <= 8'd0; C4 <= 8'd0;
                  B0 <= 8'd1; B1 <= 8'd0; B2 <= 8'd0; B3 <= 8'd0; B4 <= 8'd0;
                  L <= 4'd0; m <= 4'd1; bm_k <= 4'd0; b_val <= 8'd1;
                  st <= ST_BM;
                end
              end else begin
                cnt <= cnt + 8'd1;
              end
            end
          end

          ST_BM: begin
            if (bm_d == 8'd0) begin
              m <= m + 4'd1;
            end else begin
              C0 <= bm_nC0; C1 <= bm_nC1; C2 <= bm_nC2; C3 <= bm_nC3; C4 <= bm_nC4;
              if (({1'b0, L} << 1) <= {1'b0, bm_k}) begin
                L     <= bm_k + 4'd1 - L;
                B0 <= C0; B1 <= C1; B2 <= C2; B3 <= C3; B4 <= C4;
                b_val <= bm_d;
                m     <= 4'd1;
              end else begin
                m     <= m + 4'd1;
              end
            end
            if (bm_k == 4'd7)
              st <= ST_OMEGA;
            else
              bm_k <= bm_k + 4'd1;
          end

          ST_OMEGA: begin
            if (L == 4'd0 || L > TMAX[3:0]) begin
              st       <= ST_IDLE;
              done     <= 1'b1;
              fec_fail <= 1'b1;
            end else begin
              W0       <= syn[0];
              W1       <= syn[1] ^ vibe_gf256_mul(C1, syn[0]);
              W2       <= syn[2] ^ vibe_gf256_mul(C1, syn[1]) ^ vibe_gf256_mul(C2, syn[0]);
              W3       <= syn[3] ^ vibe_gf256_mul(C1, syn[2]) ^ vibe_gf256_mul(C2, syn[1]) ^
                          vibe_gf256_mul(C3, syn[0]);
              p_base   <= 8'd0;
              xp       <= 8'd1;
              yp       <= 8'd1;
              nroots   <= 4'd0;
              bad_root <= 1'b0;
              st       <= ST_CHIEN;
            end
          end

          ST_CHIEN: begin
            case (p_base[6:3])
              4'd0:  cw[63:0]    <= cw[63:0]    ^ ch_mask64;
              4'd1:  cw[127:64]  <= cw[127:64]  ^ ch_mask64;
              4'd2:  cw[191:128] <= cw[191:128] ^ ch_mask64;
              4'd3:  cw[255:192] <= cw[255:192] ^ ch_mask64;
              4'd4:  cw[319:256] <= cw[319:256] ^ ch_mask64;
              4'd5:  cw[383:320] <= cw[383:320] ^ ch_mask64;
              4'd6:  cw[447:384] <= cw[447:384] ^ ch_mask64;
              4'd7:  cw[511:448] <= cw[511:448] ^ ch_mask64;
              4'd8:  cw[575:512] <= cw[575:512] ^ ch_mask64;
              4'd9:  cw[639:576] <= cw[639:576] ^ ch_mask64;
              4'd10: cw[703:640] <= cw[703:640] ^ ch_mask64;
              4'd11: cw[767:704] <= cw[767:704] ^ ch_mask64;
              4'd12: cw[831:768] <= cw[831:768] ^ ch_mask64;
              4'd13: cw[895:832] <= cw[895:832] ^ ch_mask64;
              4'd14: cw[959:896] <= cw[959:896] ^ ch_mask64;
              default: cw[1023:960] <= cw[1023:960] ^ ch_mask64;
            endcase
            s0       <= s0 ^ ch_es0; s1 <= s1 ^ ch_es1; s2 <= s2 ^ ch_es2; s3 <= s3 ^ ch_es3;
            s4       <= s4 ^ ch_es4; s5 <= s5 ^ ch_es5; s6 <= s6 ^ ch_es6; s7 <= s7 ^ ch_es7;
            nroots   <= nroots + ch_hits;
            if (ch_bad) bad_root <= 1'b1;
            xp       <= ch_next_xp;
            yp       <= ch_next_yp;
            if (p_base == 8'd120)
              st <= ST_VERIFY;
            else
              p_base <= p_base + 8'd8;
          end

          ST_VERIFY: begin
            st <= ST_IDLE;
            done <= 1'b1;
            if (({s0, s1, s2, s3, s4, s5, s6, s7} == 64'd0) && !bad_root && (nroots == L)) begin
              fec_fail <= 1'b0;
              data_out <= cw[1023:64];
            end else begin
              fec_fail <= 1'b1;
            end
          end

          default: st <= ST_IDLE;
        endcase
      end
    end
  end
endmodule
