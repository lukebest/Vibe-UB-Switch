// AS-0.1 §12 / FS-0.2.6: credit consume ceil(DLLDP_flits/n), n default 8.
// Pending-to-return is a cell count. Pending >= 1024 cell → backpressure NW
// and force Crd_Ack (VIBE_CREDIT_THRESH stays 1024; not 1024×n flits).
// Timeout 1us → DL Protocol Error. CFG0 DLLCB does not consume credit.
// No credit underflow code.
module vibe_dll_credit #(
  parameter int INIT_CREDITS = 128
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        port_rst,
  input  logic        link_up,
  input  logic [7:0]  grain_n,     // 1,2,4,...,128 default 8
  input  logic        consume_vld,
  input  logic [9:0]  consume_flits,
  input  logic        is_cfg0,
  input  logic        credit_ret,
  input  logic [15:0] credit_ret_n,
  input  logic        crd_ack_sent,
  input  logic        peer_crd_vld,
  input  logic [15:0] peer_crd_cells,
  output logic [15:0] pending,
  output logic        credit_low,
  output logic        force_crd_ack,
  output logic        bp_nw,
  output logic        proto_err,
  output logic        fc_ovf
);
  `include "vibe_ub_params.vh"

  logic [15:0] cells;
  logic [15:0] avail_cells;
  logic        init_done;
  logic [15:0] pend;
  logic [10:0] to;

  // flits → cells. n=0 → 0. Same grain for consume and pending-to-return.
  function automatic [15:0] ceil_div;
    input [15:0] flits;
    input [7:0]  n;
    begin
      if (n == 8'd0) ceil_div = 16'd0;
      else ceil_div = ({1'b0, flits} + {9'd0, n} - 17'd1) / {9'd0, n};
    end
  endfunction

  assign pending       = pend;
  assign force_crd_ack = (pend >= VIBE_CREDIT_THRESH[15:0]) || (!consume_vld && pend != 16'd0);
  assign bp_nw         = (pend >= VIBE_CREDIT_THRESH[15:0]);
  assign credit_low    = (avail_cells == 16'd0);

  wire        do_consume    = consume_vld && !is_cfg0;
  wire [15:0] consume_cells = do_consume ? ceil_div({6'd0, consume_flits}, grain_n) : 16'd0;
  // 17-bit sums so Flow Control Overflow (>65535) is reachable without wrapping.
  wire [16:0] cells_sum     = {1'b0, cells} + {1'b0, consume_cells};
  wire [16:0] avail_add     = {1'b0, avail_cells} + (peer_crd_vld ? {1'b0, peer_crd_cells} : 17'd0);
  wire [15:0] avail_sat     = (avail_add > 17'd65535) ? 16'd65535 : avail_add[15:0];
  wire [15:0] avail_next    = (avail_sat > consume_cells) ? (avail_sat - consume_cells) : 16'd0;

  // pend tracks cells owed to peer (added by RX credit_ret, cleared by TX crd_ack_sent).
  wire [16:0] pend_base = crd_ack_sent ? 17'd0 : {1'b0, pend};
  wire [16:0] pend_sum  = pend_base + (credit_ret ? {1'b0, credit_ret_n} : 17'd0);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cells       <= 16'd0;
      avail_cells <= 16'd0;
      init_done   <= 1'b0;
      pend        <= 16'd0;
      to          <= 11'd0;
      proto_err   <= 1'b0;
      fc_ovf      <= 1'b0;
    end else if (port_rst || !link_up) begin
      cells       <= 16'd0;
      avail_cells <= 16'd0;
      init_done   <= 1'b0;
      pend        <= 16'd0;
      to          <= 11'd0;
    end else begin
      if (!init_done) begin
        init_done   <= 1'b1;
        avail_cells <= INIT_CREDITS[15:0];
      end else begin
        avail_cells <= avail_next;
        if (peer_crd_vld && (avail_add > 17'd65535))
          fc_ovf <= 1'b1;
      end

      if (do_consume) begin
        if (cells_sum > 17'd65535) begin
          fc_ovf <= 1'b1;
          cells  <= 16'd65535;
        end else
          cells  <= cells_sum[15:0];
      end

      pend <= (pend_sum > 17'd65535) ? 16'd65535 : pend_sum[15:0];
      if (credit_ret || crd_ack_sent)
        to <= VIBE_US_CYC[10:0];
      else if (pend != 16'd0) begin
        if (to == 11'd0) proto_err <= 1'b1;
        else             to <= to - 11'd1;
      end
    end
  end
endmodule
