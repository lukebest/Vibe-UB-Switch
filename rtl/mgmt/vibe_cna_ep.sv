// AS-0.1.2 §9/§13: CFG6 terminate if DCNA==mgmt CNA AND CNA written, OR NLP=1, OR opcode 0x10.
// ICRC only as sender/receiver. Transit has no ICRC unit.
// Power-on CNA UNKNOWN: do not match until static write.
// CFG6 R/W of named subset (incl. Table D-103 Port Reset): official opcode
// 0x10 payload packing / Appendix D offsets are 未知 — do not invent.
// This module echos the request; it does not assemble a CFG6 CSR read.
module vibe_cna_ep (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [15:0]  cna,
  input  logic         cna_written,
  input  logic [3:0]   fab_mgmt_cfg6_hit,
  input  logic [511:0] fab_mgmt_cfg6_data [0:3],
  output logic [3:0]   mgmt_fab_cfg6_consume,
  output logic [511:0] mgmt_nw_data [0:3],
  output logic [3:0]   mgmt_nw_vld,
  input  logic [3:0]   mgmt_nw_ready,
  output logic         icrc_fail
);
  `include "vibe_ub_fn.vh"

  localparam logic [1:0] ST_IDLE  = 2'd0;
  localparam logic [1:0] ST_START = 2'd1;
  localparam logic [1:0] ST_FEED  = 2'd2;
  localparam logic [1:0] ST_WAIT  = 2'd3;

  function automatic [7:0] beat_byte;
    input [511:0] beat;
    input [5:0]   bi;
    begin
      if (bi < 6'd20)
        beat_byte = beat[352 + 8*bi +: 8];
      else if (bi < 6'd40)
        beat_byte = beat[192 + 8*(bi - 6'd20) +: 8];
      else if (bi < 6'd60)
        beat_byte = beat[32 + 8*(bi - 6'd40) +: 8];
      else
        beat_byte = 8'd0;
    end
  endfunction

  logic [3:0]   pend;
  logic [3:0]   hit_d;
  logic [511:0] buf_data [0:3];
  logic [3:0]   out_vld_q;
  logic [511:0] out_data_q [0:3];

  logic [1:0]   st;
  logic [1:0]   cur_p;
  logic [5:0]   bi, end_bi;
  logic [31:0]  rx_icrc_q;

  logic         icrc_start, icrc_vld, icrc_last, icrc_done;
  logic [7:0]   icrc_byte;
  logic [31:0]  icrc_out;

  vibe_icrc u_icrc (
    .clk(clk), .rst_n(rst_n),
    .start(icrc_start), .in_vld(icrc_vld), .in_byte(icrc_byte), .last(icrc_last),
    .crc_out(icrc_out), .done(icrc_done)
  );

  assign mgmt_nw_data[0] = out_data_q[0];
  assign mgmt_nw_data[1] = out_data_q[1];
  assign mgmt_nw_data[2] = out_data_q[2];
  assign mgmt_nw_data[3] = out_data_q[3];

  logic [3:0]   term_p;
  logic [159:0] f0;
  integer       p;
  always @* begin
    f0 = 160'd0;
    for (p = 0; p < 4; p = p + 1) begin
      f0 = vibe_nw512_flit0(fab_mgmt_cfg6_data[p]);
      term_p[p] = fab_mgmt_cfg6_hit[p] &&
                  (vibe_lph_cfg(f0) == 4'd6) &&
                  vibe_cfg6_should_term(cna_written, cna, f0);
      mgmt_fab_cfg6_consume[p] = term_p[p] && !hit_d[p] && !pend[p] && !out_vld_q[p];
      mgmt_nw_vld[p]           = out_vld_q[p];
    end
  end

  wire [1:0]   pick_p  = pend[0] ? 2'd0 : pend[1] ? 2'd1 : pend[2] ? 2'd2 : 2'd3;
  wire [511:0] cur_b   = buf_data[cur_p];
  wire [15:0]  raw_len = vibe_pkt_bytes(vibe_nw512_flit0(cur_b));
  wire [5:0]   cur_len = (raw_len > 16'd60) ? 6'd60 :
                         (raw_len < 16'd20) ? 6'd20 : raw_len[5:0];
  wire [7:0]   raw_b   = beat_byte(cur_b, bi);
  // UB 2.0 §5.3.7: CFG6 ICRC covers NTH..end-4 with CCI (bytes 8..9) and LBF (byte 10) masked to 1s.
  wire [7:0]   mask_b  = (bi == 6'd8 || bi == 6'd9 || bi == 6'd10) ? 8'hFF : raw_b;

  assign icrc_start = (st == ST_START);
  assign icrc_vld   = (st == ST_FEED);
  assign icrc_byte  = mask_b;
  assign icrc_last  = (st == ST_FEED) && (bi == end_bi);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pend      <= 4'd0;
      hit_d     <= 4'd0;
      out_vld_q <= 4'd0;
      st        <= ST_IDLE;
      cur_p     <= 2'd0;
      bi        <= 6'd0;
      end_bi    <= 6'd0;
      rx_icrc_q <= 32'd0;
      icrc_fail <= 1'b0;
      for (p = 0; p < 4; p = p + 1) begin
        buf_data[p]   <= 512'd0;
        out_data_q[p] <= 512'd0;
      end
    end else begin
      icrc_fail <= 1'b0;
      hit_d     <= fab_mgmt_cfg6_hit;

      for (p = 0; p < 4; p = p + 1) begin
        if (out_vld_q[p] && mgmt_nw_ready[p])
          out_vld_q[p] <= 1'b0;
        if (mgmt_fab_cfg6_consume[p]) begin
          buf_data[p] <= fab_mgmt_cfg6_data[p];
          pend[p]     <= 1'b1;
        end
      end

      case (st)
        ST_IDLE: begin
          if (|pend) begin
            cur_p <= pick_p;
            st    <= ST_START;
          end
        end
        ST_START: begin
          bi        <= 6'd4;
          end_bi    <= cur_len - 6'd5;
          rx_icrc_q <= {beat_byte(cur_b, cur_len - 6'd1),
                        beat_byte(cur_b, cur_len - 6'd2),
                        beat_byte(cur_b, cur_len - 6'd3),
                        beat_byte(cur_b, cur_len - 6'd4)};
          st        <= ST_FEED;
        end
        ST_FEED: begin
          if (bi == end_bi)
            st <= ST_WAIT;
          else
            bi <= bi + 6'd1;
        end
        ST_WAIT: begin
          if (icrc_done) begin
            st          <= ST_IDLE;
            pend[cur_p] <= 1'b0;
            if (icrc_out == rx_icrc_q) begin
              out_vld_q[cur_p]  <= 1'b1;
              out_data_q[cur_p] <= buf_data[cur_p];
            end else begin
              icrc_fail <= 1'b1;
            end
          end
        end
        default: st <= ST_IDLE;
      endcase
    end
  end
endmodule
