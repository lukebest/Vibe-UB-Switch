module vibe_pcs_rx_fec (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [2:0]   fec_mode,
  input  logic [511:0] beat_data,
  input  logic         beat_vld,
  output logic         beat_ready,
  output logic [959:0] win_data,
  output logic         win_vld,
  input  logic         win_ready,
  input  logic         am_gap, // 1: drop half-CW so 1024b does not straddle AMCTL
  output logic         fec_fail
);
  `include "vibe_ub_params.vh"
  `include "vibe_ub_fn.vh"

  localparam logic [1:0] CORR_IDLE   = 2'd0;
  localparam logic [1:0] CORR_BM     = 2'd1;
  localparam logic [1:0] CORR_OMEGA  = 2'd2;
  localparam logic [1:0] CORR_CHIEN  = 2'd3;

  logic [511:0]  hi;
  logic          have_hi;
  logic [1:0]    cst;
  logic          verifying;
  logic [1023:0] cw_buf;
  logic [7:0]    syn [0:7];
  logic [7:0]    C0, C1, C2, C3, C4;
  logic [7:0]    B0, B1, B2, B3, B4;
  logic [3:0]    L, m, bm_k;
  logic [7:0]    b_val;
  logic [7:0]    W0, W1, W2, W3;
  logic [7:0]    p_base, xp, yp;
  logic [3:0]    nroots;
  logic          bad_root;

  wire       bypass    = (fec_mode == VIBE_FEC_BYPASS);
  wire [3:0] tmax_now  = (fec_mode == VIBE_FEC_T2) ? 4'd2 :
                         (fec_mode == VIBE_FEC_T4) ? 4'd4 : 4'd0;
  wire       corr_busy = (cst != CORR_IDLE) || verifying;

  // Accept a beat only when output window is free and error correction engine is idle.
  assign beat_ready = !win_vld && !corr_busy;

  function automatic [7:0] gf_mul2;
    input [7:0] a;
    begin
      gf_mul2 = a[7] ? {a[6:0], 1'b0} ^ 8'h1D : {a[6:0], 1'b0};
    end
  endfunction

  // Same recurrence as vibe_rs128_120_dec, all 128 symbols in one shot.
  function automatic [63:0] rs_syndromes;
    input [1023:0] cw;
    integer i;
    logic [7:0] s0, s1, s2, s3, s4, s5, s6, s7, sym;
    begin
      s0 = 8'd0; s1 = 8'd0; s2 = 8'd0; s3 = 8'd0;
      s4 = 8'd0; s5 = 8'd0; s6 = 8'd0; s7 = 8'd0;
      for (i = 0; i < 128; i = i + 1) begin
        sym = cw[1023-8*i -: 8];
        s0 = s0 ^ sym;
        s1 = gf_mul2(s1) ^ sym;
        s2 = vibe_gf256_mul(s2, 8'd4) ^ sym;
        s3 = vibe_gf256_mul(s3, 8'd8) ^ sym;
        s4 = vibe_gf256_mul(s4, 8'd16) ^ sym;
        s5 = vibe_gf256_mul(s5, 8'd32) ^ sym;
        s6 = vibe_gf256_mul(s6, 8'd64) ^ sym;
        s7 = vibe_gf256_mul(s7, 8'd128) ^ sym;
      end
      rs_syndromes = {s0, s1, s2, s3, s4, s5, s6, s7};
    end
  endfunction

  wire [1023:0] cw_now  = {hi, beat_data};
  wire [63:0]   syn_now = rs_syndromes(cw_now);
  wire [63:0]   syn_chk = rs_syndromes(cw_buf);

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
  logic [3:0]  ch_hits;
  logic        ch_bad;
  logic [7:0]  ch_next_xp, ch_next_yp;
  integer      cg;
  always @* begin : chien_eval
    logic [7:0] cur_x, cur_y, y2, y3, y4, lam, lamp, omg, err;
    cur_x     = xp;
    cur_y     = yp;
    ch_mask64 = 64'd0;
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
      cur_x = gf_mul2(cur_x);
      cur_y = vibe_gf256_mul(cur_y, 8'h8E);
    end
    ch_next_xp = cur_x;
    ch_next_yp = cur_y;
  end

  integer si;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      hi       <= 512'd0;
      have_hi  <= 1'b0;
      win_data <= 960'd0;
      win_vld  <= 1'b0;
      fec_fail <= 1'b0;
      cst      <= CORR_IDLE;
      verifying <= 1'b0;
      cw_buf   <= 1024'd0;
      for (si = 0; si < 8; si = si + 1) syn[si] <= 8'd0;
      C0 <= 8'd1; C1 <= 8'd0; C2 <= 8'd0; C3 <= 8'd0; C4 <= 8'd0;
      B0 <= 8'd1; B1 <= 8'd0; B2 <= 8'd0; B3 <= 8'd0; B4 <= 8'd0;
      L <= 4'd0; m <= 4'd1; bm_k <= 4'd0; b_val <= 8'd1;
      W0 <= 8'd0; W1 <= 8'd0; W2 <= 8'd0; W3 <= 8'd0;
      p_base <= 8'd0; xp <= 8'd1; yp <= 8'd1;
      nroots <= 4'd0; bad_root <= 1'b0;
    end else begin
      fec_fail <= 1'b0;
      if (win_vld && win_ready)
        win_vld <= 1'b0;

      // AMCTL-gap pulse: start the post-AM 512 run with have_hi=0 (hunt
      // and locked). TX inserts AM only between 5×512 groups.
      if (am_gap)
        have_hi <= 1'b0;

      if (verifying) begin
        verifying <= 1'b0;
        if ((syn_chk == 64'd0) && !bad_root && (nroots == L)) begin
          win_data <= cw_buf[1023:64];
          win_vld  <= 1'b1;
          fec_fail <= 1'b0;
        end else begin
          fec_fail <= 1'b1;
        end
      end else begin
        case (cst)
          CORR_IDLE: begin
            if (beat_vld && beat_ready) begin
              if (!have_hi || am_gap) begin
                hi      <= beat_data;
                have_hi <= 1'b1;
              end else begin
                // Consume the 1024b either way so pairing stays on the 2×512 grid.
                have_hi <= 1'b0;
                if (bypass || (syn_now == 64'd0)) begin
                  win_data <= {hi, beat_data[511:64]};
                  win_vld  <= 1'b1;
                end else if (tmax_now == 4'd0) begin
                  fec_fail <= 1'b1;
                end else begin
                  cw_buf <= cw_now;
                  syn[0] <= syn_now[63:56]; syn[1] <= syn_now[55:48];
                  syn[2] <= syn_now[47:40]; syn[3] <= syn_now[39:32];
                  syn[4] <= syn_now[31:24]; syn[5] <= syn_now[23:16];
                  syn[6] <= syn_now[15:8];  syn[7] <= syn_now[7:0];
                  C0 <= 8'd1; C1 <= 8'd0; C2 <= 8'd0; C3 <= 8'd0; C4 <= 8'd0;
                  B0 <= 8'd1; B1 <= 8'd0; B2 <= 8'd0; B3 <= 8'd0; B4 <= 8'd0;
                  L <= 4'd0; m <= 4'd1; bm_k <= 4'd0; b_val <= 8'd1;
                  cst <= CORR_BM;
                end
              end
            end
          end

          CORR_BM: begin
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
              cst <= CORR_OMEGA;
            else
              bm_k <= bm_k + 4'd1;
          end

          CORR_OMEGA: begin
            if (L == 4'd0 || L > tmax_now) begin
              cst      <= CORR_IDLE;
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
              cst      <= CORR_CHIEN;
            end
          end

          CORR_CHIEN: begin
            case (p_base[6:3])
              4'd0:  cw_buf[63:0]    <= cw_buf[63:0]    ^ ch_mask64;
              4'd1:  cw_buf[127:64]  <= cw_buf[127:64]  ^ ch_mask64;
              4'd2:  cw_buf[191:128] <= cw_buf[191:128] ^ ch_mask64;
              4'd3:  cw_buf[255:192] <= cw_buf[255:192] ^ ch_mask64;
              4'd4:  cw_buf[319:256] <= cw_buf[319:256] ^ ch_mask64;
              4'd5:  cw_buf[383:320] <= cw_buf[383:320] ^ ch_mask64;
              4'd6:  cw_buf[447:384] <= cw_buf[447:384] ^ ch_mask64;
              4'd7:  cw_buf[511:448] <= cw_buf[511:448] ^ ch_mask64;
              4'd8:  cw_buf[575:512] <= cw_buf[575:512] ^ ch_mask64;
              4'd9:  cw_buf[639:576] <= cw_buf[639:576] ^ ch_mask64;
              4'd10: cw_buf[703:640] <= cw_buf[703:640] ^ ch_mask64;
              4'd11: cw_buf[767:704] <= cw_buf[767:704] ^ ch_mask64;
              4'd12: cw_buf[831:768] <= cw_buf[831:768] ^ ch_mask64;
              4'd13: cw_buf[895:832] <= cw_buf[895:832] ^ ch_mask64;
              4'd14: cw_buf[959:896] <= cw_buf[959:896] ^ ch_mask64;
              default: cw_buf[1023:960] <= cw_buf[1023:960] ^ ch_mask64;
            endcase
            nroots   <= nroots + ch_hits;
            if (ch_bad) bad_root <= 1'b1;
            xp       <= ch_next_xp;
            yp       <= ch_next_yp;
            if (p_base == 8'd120) begin
              cst       <= CORR_IDLE;
              verifying <= 1'b1;
            end else begin
              p_base <= p_base + 8'd8;
            end
          end

          default: cst <= CORR_IDLE;
        endcase
      end
    end
  end
endmodule
