// AS-0.1.2 / FS-0.2.7 overlay B: 640b PCS → 4 flits, unBCRC (wire flits
// including CRC in last 32b of the group), pack to 512b NW beats with
// remainder. LPH is the first 160b flit of the assembled packet.
// After EOP, drop intra-group leftover (Null pad + BCRC tail) so it
// cannot prefix the next SOP. CFG0 terminate. FEC/BCRC fail → Go-Back-N.
// dll_rxbuf = 1024 flit/VL.
module vibe_dll_rx #(
  parameter int RXBUF = 1024
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         port_rst,
  input  logic         link_up,
  input  logic         fec_fail,
  input  logic         drop_data,
  input  logic [639:0] pcs_dll_data,
  input  logic         pcs_dll_vld,
  output logic         pcs_dll_ready,
  output logic [511:0] dll_nw_data,
  output logic         dll_nw_vld,
  input  logic         dll_nw_ready,
  output logic         cfg0_hit,
  output logic [639:0] cfg0_data,
  output logic         bcrc_fail,
  output logic         start_retry,
  output logic         rx_ovf,
  output logic         start_ack,
  output logic         rx_retry_ack,
  output logic         rx_crd_ack,
  output logic [15:0]  rx_crd_cells,
  output logic [7:0]   rx_ack_flits,
  output logic [7:0]   rx_rcv_ptr_out,
  output logic [7:0]   local_rcv_ptr,
  output logic         rx_pop_vld
);
  `include "vibe_ub_fn.vh"

  localparam int BEATS = (RXBUF >= 4) ? (RXBUF / 4) : 1;
  localparam int BW    = (BEATS > 1)  ? $clog2(BEATS) : 1;

  logic [639:0] rbuf [0:(16*BEATS)-1];
  logic [10:0]  wptr [0:15];
  logic [10:0]  rptr [0:15];
  logic [639:0] hold;
  logic         have;
  logic [3:0]   cur_vl;
  logic [3:0]   rd_rr;
  logic [1279:0] by_lj;
  logic [7:0]    by_n;
  logic          pkt_act;
  logic [15:0]   pkt_left;
  logic [15:0]   rx_pkt_rem;
  logic [3:0]    rx_pkt_vl;
  logic          prev_retry_req;
  integer        v;

  wire [159:0] f0           = pcs_dll_data[639:480];
  wire [3:0]   cfg          = vibe_lph_cfg(f0);
  wire [3:0]   ctrl         = f0[23:20];
  wire [3:0]   sub          = f0[19:16];
  wire [3:0]   vl           = vibe_lph_vl(f0);
  wire         is_cfg0      = (cfg == 4'd0);
  wire         is_dllcb     = is_cfg0 && (pcs_dll_data[479:32] == 448'd0) &&
                              (((ctrl == 4'd1) && (sub <= 4'd2)) || ((ctrl == 4'd2) && (sub == 4'd4)));
  wire         beat_is_cfg0 = is_dllcb || ((rx_pkt_rem == 16'd0) && is_cfg0);
  wire [3:0]   wr_vl        = (rx_pkt_rem == 16'd0) ? vl : rx_pkt_vl;
  wire [15:0]  sop_pkt_raw  = vibe_pkt_bytes(f0);
  wire [15:0]  sop_pkt_b    = (sop_pkt_raw < 16'd20) ? 16'd20 : sop_pkt_raw;
  wire         beat_is_null = (pcs_dll_data == 640'd0);
  wire [29:0]  calc_crc     = vibe_crc30_beat608(pcs_dll_data[639:480],
                                                 pcs_dll_data[479:320],
                                                 pcs_dll_data[319:160],
                                                 pcs_dll_data[159:32]);
  wire         beat_crc_ok  = beat_is_null || ((pcs_dll_data[29:0] == calc_crc) && !pcs_dll_data[30]);
  wire         drop_mask    = (drop_data && !rx_retry_ack) || bcrc_fail;

  assign pcs_dll_ready = 1'b1;
  assign start_retry   = fec_fail || bcrc_fail;

  wire [15:0] vl_ne;
  genvar gv;
  generate
    for (gv = 0; gv < 16; gv = gv + 1) begin : g_vl_ne
      assign vl_ne[gv] = (wptr[gv] != rptr[gv]);
    end
  endgenerate

  logic       idle_hit;
  logic [3:0] idle_vl;
  logic [3:0] cand_vl;
  integer     iv;
  always @* begin
    idle_hit = 1'b0;
    idle_vl  = 4'd0;
    cand_vl  = 4'd0;
    for (iv = 0; iv < 16; iv = iv + 1) begin
      cand_vl = rd_rr + iv[3:0];
      if (!idle_hit && vl_ne[cand_vl]) begin
        idle_hit = 1'b1;
        idle_vl  = cand_vl;
      end
    end
  end

  wire [15:0] hdr_bytes_raw = vibe_pkt_bytes(by_lj[1279:1120]);
  wire [15:0] hdr_bytes     = (hdr_bytes_raw < 16'd20) ? 16'd20 : hdr_bytes_raw;
  wire        need_hdr      = !pkt_act && (by_n >= 8'd20);
  wire [15:0] left_now  = need_hdr ? hdr_bytes : pkt_left;
  wire        have_pkt  = pkt_act || need_hdr;
  wire [7:0]  emit_n    = (have_pkt && (left_now >= 16'd64) && (by_n >= 8'd64)) ? 8'd64 :
                          (have_pkt && (left_now > 16'd0) && (left_now <= 16'd64) &&
                           (by_n >= left_now[7:0])) ? left_now[7:0] : 8'd0;
  wire        can_emit  = (emit_n != 8'd0) && (!dll_nw_vld || dll_nw_ready);

  wire        can_pop_idle = !have && !pkt_act && (by_n == 8'd0) && idle_hit;
  wire        can_pop_cont = !have && (by_n <= 8'd80) && have_pkt &&
                             (left_now > {8'b0, by_n}) && vl_ne[cur_vl];
  wire        do_pop       = can_pop_idle || can_pop_cont;
  wire [3:0]  pop_vl       = can_pop_idle ? idle_vl : cur_vl;

  wire [BW-1:0] wr_bidx    = (BEATS > 1) ? wptr[wr_vl][BW+1:2] : {BW{1'b0}};
  wire [BW-1:0] rd_bidx    = (BEATS > 1) ? rptr[pop_vl][BW+1:2] : {BW{1'b0}};
  wire [BW+3:0] rbuf_waddr = {wr_vl, wr_bidx};
  wire [BW+3:0] rbuf_raddr = {pop_vl, rd_bidx};
  wire          rbuf_we    = link_up && !port_rst && pcs_dll_vld && pcs_dll_ready &&
                             !fec_fail && !beat_is_null && beat_crc_ok && !beat_is_cfg0 &&
                             !drop_mask && ((wptr[wr_vl] - rptr[wr_vl]) < RXBUF[10:0]);

  always @(posedge clk) begin
    if (rbuf_we)
      rbuf[rbuf_waddr] <= pcs_dll_data;
    if (link_up && !port_rst && do_pop)
      hold <= rbuf[rbuf_raddr];
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      have           <= 1'b0;
      cur_vl         <= 4'd0;
      rd_rr          <= 4'd0;
      dll_nw_data    <= 512'd0;
      dll_nw_vld     <= 1'b0;
      cfg0_hit       <= 1'b0;
      cfg0_data      <= 640'd0;
      bcrc_fail      <= 1'b0;
      rx_ovf         <= 1'b0;
      start_ack      <= 1'b0;
      rx_retry_ack   <= 1'b0;
      rx_crd_ack     <= 1'b0;
      rx_crd_cells   <= 16'd0;
      rx_ack_flits   <= 8'd0;
      rx_rcv_ptr_out <= 8'd0;
      local_rcv_ptr  <= 8'd0;
      rx_pop_vld     <= 1'b0;
      rx_pkt_rem     <= 16'd0;
      rx_pkt_vl      <= 4'd0;
      prev_retry_req <= 1'b0;
      by_lj          <= 1280'd0;
      by_n           <= 8'd0;
      pkt_act        <= 1'b0;
      pkt_left       <= 16'd0;
      for (v = 0; v < 16; v = v + 1) begin
        wptr[v] <= 11'd0;
        rptr[v] <= 11'd0;
      end
    end else if (port_rst || !link_up) begin
      have           <= 1'b0;
      cur_vl         <= 4'd0;
      rd_rr          <= 4'd0;
      dll_nw_vld     <= 1'b0;
      cfg0_hit       <= 1'b0;
      bcrc_fail      <= 1'b0;
      start_ack      <= 1'b0;
      rx_retry_ack   <= 1'b0;
      rx_crd_ack     <= 1'b0;
      rx_pop_vld     <= 1'b0;
      rx_pkt_rem     <= 16'd0;
      rx_pkt_vl      <= 4'd0;
      prev_retry_req <= 1'b0;
      local_rcv_ptr  <= 8'd0;
      pkt_act        <= 1'b0;
      if (port_rst)
        rx_ovf <= 1'b0;
      if (!link_up && (have || (by_n != 8'd0) || (|vl_ne))) begin
        dll_nw_data <= {by_lj[1279:800], 1'b0, 1'b1, 30'd0};
        dll_nw_vld  <= 1'b1;
      end
      for (v = 0; v < 16; v = v + 1) begin
        wptr[v] <= 11'd0;
        rptr[v] <= 11'd0;
      end
      by_lj    <= 1280'd0;
      by_n     <= 8'd0;
      pkt_left <= 16'd0;
    end else begin
      cfg0_hit     <= 1'b0;
      bcrc_fail    <= 1'b0;
      start_ack    <= 1'b0;
      rx_retry_ack <= 1'b0;
      rx_crd_ack   <= 1'b0;
      rx_pop_vld   <= 1'b0;

      if (dll_nw_vld && dll_nw_ready)
        dll_nw_vld <= 1'b0;

      if (fec_fail || drop_mask || rx_retry_ack)
        rx_pkt_rem <= 16'd0;

      if (pcs_dll_vld && pcs_dll_ready) begin
        if (!(!fec_fail && beat_crc_ok && !beat_is_null &&
              is_dllcb && (ctrl == 4'd1) && (sub == 4'd1)))
          prev_retry_req <= 1'b0;

        if (!fec_fail && !beat_is_null) begin
          if (!beat_crc_ok) begin
            bcrc_fail  <= 1'b1;
            rx_pkt_rem <= 16'd0;
          end else if (beat_is_cfg0) begin
            cfg0_hit  <= 1'b1;
            cfg0_data <= pcs_dll_data;
            if (is_dllcb && (ctrl == 4'd1) && (sub == 4'd1)) begin
              rx_rcv_ptr_out <= f0[71:64];
              prev_retry_req <= 1'b1;
              if (!prev_retry_req)
                start_ack <= 1'b1;
            end else if (is_dllcb && (ctrl == 4'd1) && (sub == 4'd2)) begin
              rx_retry_ack <= 1'b1;
              rx_pkt_rem   <= 16'd0;
            end else if (is_dllcb && (ctrl == 4'd2) && (sub == 4'd4)) begin
              rx_crd_ack   <= 1'b1;
              rx_ack_flits <= f0[39:32];
              rx_crd_cells <= f0[63:48];
            end
          end else if (!drop_mask) begin
            if ((wptr[wr_vl] - rptr[wr_vl]) >= RXBUF[10:0]) begin
              rx_ovf     <= 1'b1;
              rx_pkt_rem <= 16'd0;
            end else begin
              wptr[wr_vl]      <= wptr[wr_vl] + 11'd4;
              local_rcv_ptr    <= local_rcv_ptr + 8'd4;
              if (rx_pkt_rem == 16'd0) begin
                if (sop_pkt_b > 16'd80) begin
                  rx_pkt_rem <= sop_pkt_b - 16'd80;
                  rx_pkt_vl  <= vl;
                end else begin
                  rx_pkt_rem <= 16'd0;
                end
              end else begin
                rx_pkt_rem <= (rx_pkt_rem > 16'd80) ? (rx_pkt_rem - 16'd80) : 16'd0;
              end
            end
          end
        end
      end

      if (do_pop) begin
        have         <= 1'b1;
        cur_vl       <= pop_vl;
        rptr[pop_vl] <= rptr[pop_vl] + 11'd4;
        rx_pop_vld   <= 1'b1;
        if (can_pop_idle)
          rd_rr <= pop_vl + 4'd1;
      end

      if (have && (by_n <= 8'd80)) begin
        by_lj <= by_lj | ({hold, 640'b0} >> (by_n * 8));
        by_n  <= by_n + 8'd80;
        have  <= 1'b0;
      end else if (can_emit) begin
        dll_nw_data <= by_lj[1279:768] & ({512{1'b1}} << (16'd512 - emit_n * 16'd8));
        dll_nw_vld  <= 1'b1;
        by_lj   <= by_lj << (emit_n * 16'd8);
        by_n    <= by_n - emit_n;
        if (left_now <= {8'b0, emit_n}) begin
          pkt_act  <= 1'b0;
          pkt_left <= 16'd0;
          // EOP: TX Null-pads the 4-flit group; leftover is pad/BCRC.
          by_lj    <= 1280'd0;
          by_n     <= 8'd0;
        end else begin
          pkt_act  <= 1'b1;
          pkt_left <= left_now - {8'b0, emit_n};
        end
      end else if (need_hdr) begin
        pkt_act  <= 1'b1;
        pkt_left <= hdr_bytes;
      end
    end
  end
endmodule
