// AS-0.1.2 / FS-0.2.7 overlay B: 512b NW byte stream → 20B flits with
// cross-beat remainder (64B beat, 20B flit, rem 4B). Emit one 640b beat
// (4 flits + BCRC in last 32b) when a group is ready. A short EOP that
// leaves fq_n % 4 != 0 is Null-padded to the next 4-flit group (UB T2 /
// AS T1); otherwise a 1-flit packet sits forever and idle AMCTL still
// makes PMA pcs_pma_txdata nonzero. Credit consume counts data flits only.
// Backpressure if credit low / retry full / REQ|WAIT dropping data /
// pending >= 1024 cell. CFG0 does not consume credit.
module vibe_dll_tx (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         link_up,
  input  logic         status_up,
  input  logic         credit_low,
  input  logic         bp_pending,
  input  logic         drop_data,
  input  logic         can_send,
  input  logic         replay,
  input  logic [159:0] replay_flit,
  input  logic [639:0] replay_beat,
  input  logic         send_idle,
  input  logic         send_req,
  input  logic         send_ack,
  input  logic         send_crd_ack,
  input  logic [15:0]  crd_ack_cells,
  input  logic [7:0]   crd_ack_flits,
  output logic         crd_ack_sent,
  input  logic [7:0]   tx_rcv_ptr,
  input  logic [7:0]   tx_rd_ptr,
  input  logic [7:0]   tx_wr_ptr,
  input  logic [511:0] nw_dll_data,
  input  logic         nw_dll_vld,
  output logic         nw_dll_ready,
  output logic [639:0] dll_pcs_data,
  output logic         dll_pcs_vld,
  input  logic         dll_pcs_ready,
  output logic         wr_en,
  output logic         wr4_en,
  output logic [159:0] wr_flit,
  output logic [639:0] wr_beat,
  output logic         is_null,
  output logic         is_retry,
  output logic         tx_step,
  output logic         tx_data_pend,
  output logic [9:0]   consume_flits,
  output logic         consume_vld,
  output logic         consume_cfg0
);
  `include "vibe_ub_params.vh"
  `include "vibe_ub_fn.vh"

  logic [159:0] rem_lj;
  logic [4:0]   rem_b;
  logic         pkt_act;
  logic         pkt_is_cfg0;
  logic [15:0]  pkt_left;

  logic [159:0] fq [0:7];
  logic         fq_cfg0 [0:7];
  logic [3:0]   fq_n;

  wire tx_ready = dll_pcs_ready || !dll_pcs_vld;
  wire emitting = (fq_n >= 4'd4) && tx_ready &&
                  !send_idle && !send_req && !send_ack && !replay && !send_crd_ack;
  wire [3:0] fq_occ = fq_n - (emitting ? 4'd4 : 4'd0);

  assign tx_data_pend = (fq_n >= 4'd4);
  assign nw_dll_ready = link_up && status_up && !credit_low && !bp_pending &&
                    !drop_data && can_send && !replay &&
                    !send_idle && !send_req && !send_ack &&
                    (fq_occ <= 4'd4);

  assign tx_step      = tx_ready;
  assign crd_ack_sent = link_up && tx_ready && send_crd_ack &&
                        !send_ack && !send_req && !replay && !send_idle;

  wire [159:0] sop_flit  = vibe_nw512_flit0(nw_dll_data);
  wire [15:0]  sop_bytes = vibe_pkt_bytes(sop_flit);
  wire [15:0]  cur_left  = pkt_act ? pkt_left : sop_bytes;
  wire         cur_cfg0  = pkt_act ? pkt_is_cfg0 : (vibe_lph_cfg(sop_flit) == 4'd0);
  wire [6:0]   val_b     = (cur_left > 16'd64) ? 7'd64 : cur_left[6:0];
  wire [7:0]   tot_b     = {3'b0, rem_b} + {1'b0, val_b};
  wire [2:0]   n_flits   = tot_b / 8'd20;
  wire [4:0]   new_rem_b = tot_b % 8'd20;

  // Left-justified rem || valid NW bytes in a 672b window.
  reg  [671:0] stream;
  reg  [159:0] rem_c;
  reg  [511:0] nw_c;
  integer      rem_bits, val_bits, gap;
  always @* begin
    rem_bits = rem_b * 8;
    val_bits = val_b * 8;
    if (rem_b == 5'd0)
      rem_c = 160'd0;
    else
      rem_c = rem_lj & ({160{1'b1}} << (160 - rem_bits));
    if (val_b == 7'd0)
      nw_c = 512'd0;
    else
      nw_c = nw_dll_data & ({512{1'b1}} << (512 - val_bits));
    gap    = 160 - rem_bits;
    stream = {rem_c, 512'b0} | ({160'b0, nw_c} << gap);
  end

  wire [159:0] nf0 = stream[671:512];
  wire [159:0] nf1 = stream[511:352];
  wire [159:0] nf2 = stream[351:192];
  wire [159:0] nf3 = stream[191:32];
  wire [671:0] stream_sh = stream << (n_flits * 16'd160);
  wire [159:0] new_rem_lj = stream_sh[671:512];

  // Construct CFG0 DLLCB flit 0 for Retry_Ack / Retry_Req / Retry_Idle / Crd_Ack.
  reg [159:0] ctrl_f0;
  always @* begin
    ctrl_f0 = 160'd0;
    if (send_ack) begin
      ctrl_f0[23:20] = 4'd1;
      ctrl_f0[19:16] = 4'd2;
      ctrl_f0[71:64] = tx_rd_ptr;
      ctrl_f0[87:80] = tx_wr_ptr;
    end else if (send_req) begin
      ctrl_f0[23:20] = 4'd1;
      ctrl_f0[19:16] = 4'd1;
      ctrl_f0[71:64] = tx_rcv_ptr;
    end else if (send_idle) begin
      ctrl_f0[23:20] = 4'd1;
      ctrl_f0[19:16] = 4'd0;
    end else if (send_crd_ack) begin
      ctrl_f0[23:20] = 4'd2;
      ctrl_f0[19:16] = 4'd4;
      ctrl_f0[39:32] = crd_ack_flits;
      ctrl_f0[63:48] = crd_ack_cells;
    end
  end

  wire         ctrl_any = send_ack || send_req || send_idle || send_crd_ack;
  wire [159:0] tx_f0    = ctrl_any ? ctrl_f0 : fq[0];
  wire [159:0] tx_f1    = ctrl_any ? 160'd0  : fq[1];
  wire [159:0] tx_f2    = ctrl_any ? 160'd0  : fq[2];
  wire [127:0] tx_f3h   = ctrl_any ? 128'd0  : fq[3][159:32];
  wire [29:0]  tx_crc   = vibe_crc30_beat608(tx_f0, tx_f1, tx_f2, tx_f3h);
  wire [31:0]  crc_w    = {1'b0, 1'b0, tx_crc};
  wire [639:0] pcs_beat = {tx_f0, tx_f1, tx_f2, tx_f3h, crc_w};
  wire [639:0] rep_out  = (replay_beat != 640'd0) ? replay_beat : {replay_flit, 480'd0};

  assign is_null  = send_idle;
  assign is_retry = send_req || send_ack;
  assign wr_en    = emitting && !is_null && !is_retry;
  assign wr4_en   = emitting && !is_null && !is_retry;
  assign wr_flit  = fq[0];
  assign wr_beat  = pcs_beat;

  assign consume_cfg0  = fq_cfg0[0];
  assign consume_flits = 10'd4;
  assign consume_vld   = emitting && !is_null && !is_retry;

  reg [159:0] fq_nxt [0:7];
  reg         fq_cfg0_nxt [0:7];
  reg [3:0]   fq_n_nxt;
  integer     k;
  always @* begin
    for (k = 0; k < 8; k = k + 1) begin
      fq_nxt[k]      = fq[k];
      fq_cfg0_nxt[k] = fq_cfg0[k];
    end
    fq_n_nxt = fq_n;
    if (emitting) begin
      for (k = 0; k < 4; k = k + 1) begin
        fq_nxt[k]      = fq[k+4];
        fq_cfg0_nxt[k] = fq_cfg0[k+4];
      end
      for (k = 4; k < 8; k = k + 1) begin
        fq_nxt[k]      = 160'd0;
        fq_cfg0_nxt[k] = 1'b0;
      end
      fq_n_nxt = fq_n - 4'd4;
    end
    if (nw_dll_vld && nw_dll_ready) begin
      if (n_flits >= 3'd1) begin
        fq_nxt[fq_n_nxt]        = nf0;
        fq_cfg0_nxt[fq_n_nxt]   = cur_cfg0;
      end
      if (n_flits >= 3'd2) begin
        fq_nxt[fq_n_nxt + 4'd1]      = nf1;
        fq_cfg0_nxt[fq_n_nxt + 4'd1] = cur_cfg0;
      end
      if (n_flits >= 3'd3) begin
        fq_nxt[fq_n_nxt + 4'd2]      = nf2;
        fq_cfg0_nxt[fq_n_nxt + 4'd2] = cur_cfg0;
      end
      if (n_flits >= 3'd4) begin
        fq_nxt[fq_n_nxt + 4'd3]      = nf3;
        fq_cfg0_nxt[fq_n_nxt + 4'd3] = cur_cfg0;
      end
      fq_n_nxt = fq_n_nxt + {1'b0, n_flits};
      // EOP: pad leftover data flits with Null Blocks to a 4-flit group.
      if (cur_left <= {9'b0, val_b}) begin
        if (fq_n_nxt[1:0] != 2'b00) begin
          fq_nxt[fq_n_nxt]      = 160'd0;
          fq_cfg0_nxt[fq_n_nxt] = cur_cfg0;
          fq_n_nxt = fq_n_nxt + 4'd1;
        end
        if (fq_n_nxt[1:0] != 2'b00) begin
          fq_nxt[fq_n_nxt]      = 160'd0;
          fq_cfg0_nxt[fq_n_nxt] = cur_cfg0;
          fq_n_nxt = fq_n_nxt + 4'd1;
        end
        if (fq_n_nxt[1:0] != 2'b00) begin
          fq_nxt[fq_n_nxt]      = 160'd0;
          fq_cfg0_nxt[fq_n_nxt] = cur_cfg0;
          fq_n_nxt = fq_n_nxt + 4'd1;
        end
      end
    end
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rem_lj      <= 160'd0;
      rem_b       <= 5'd0;
      pkt_act     <= 1'b0;
      pkt_is_cfg0 <= 1'b0;
      pkt_left    <= 16'd0;
      fq_n        <= 4'd0;
      dll_pcs_data <= 640'd0;
      dll_pcs_vld  <= 1'b0;
      for (k = 0; k < 8; k = k + 1) begin
        fq[k]      <= 160'd0;
        fq_cfg0[k] <= 1'b0;
      end
    end else if (!link_up) begin
      rem_lj      <= 160'd0;
      rem_b       <= 5'd0;
      pkt_act     <= 1'b0;
      pkt_is_cfg0 <= 1'b0;
      pkt_left    <= 16'd0;
      fq_n        <= 4'd0;
      dll_pcs_vld  <= 1'b0;
      for (k = 0; k < 8; k = k + 1)
        fq_cfg0[k] <= 1'b0;
    end else begin
      for (k = 0; k < 8; k = k + 1) begin
        fq[k]      <= fq_nxt[k];
        fq_cfg0[k] <= fq_cfg0_nxt[k];
      end
      fq_n <= fq_n_nxt;

      if (send_ack || send_req || send_idle || send_crd_ack) begin
        if (tx_ready) begin
          dll_pcs_data <= pcs_beat;
          dll_pcs_vld  <= 1'b1;
        end
      end else if (replay) begin
        if (tx_ready) begin
          dll_pcs_data <= rep_out;
          dll_pcs_vld  <= 1'b1;
        end
      end else if (emitting) begin
        dll_pcs_data <= pcs_beat;
        dll_pcs_vld  <= 1'b1;
      end else if (dll_pcs_vld && dll_pcs_ready) begin
        dll_pcs_vld <= 1'b0;
      end

      if (nw_dll_vld && nw_dll_ready) begin
        if (cur_left <= {9'b0, val_b}) begin
          pkt_act     <= 1'b0;
          pkt_is_cfg0 <= 1'b0;
          pkt_left    <= 16'd0;
          rem_b       <= 5'd0;
          rem_lj      <= 160'd0;
        end else begin
          pkt_act     <= 1'b1;
          pkt_is_cfg0 <= cur_cfg0;
          pkt_left    <= cur_left - {9'b0, val_b};
          rem_b       <= new_rem_b;
          rem_lj      <= new_rem_lj;
        end
      end
    end
  end
endmodule
