// AS-0.1 §12: DLL wrapper — sm, tx, rx, credit, retry_buf, retry_req_sm, retry_ack_sm.
module vibe_dll #(
  parameter int RETRY_WAIT_CYC = 12500
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         port_rst,
  input  logic         device_rst,
  input  logic         link_up,
  input  logic         fec_fail,
  input  logic [511:0] nw_dll_data,
  input  logic         nw_dll_vld,
  output logic         nw_dll_ready,
  output logic [511:0] dll_nw_data,
  output logic         dll_nw_vld,
  input  logic         dll_nw_ready,
  output logic [639:0] dll_pcs_data,
  output logic         dll_pcs_vld,
  input  logic         dll_pcs_ready,
  input  logic [639:0] pcs_dll_data,
  input  logic         pcs_dll_vld,
  output logic         pcs_dll_ready,
  output logic         status_up,
  output logic         disabled,
  output logic         retrain_req,
  output logic         retry_error,
  output logic         proto_err,
  output logic         fc_ovf,
  output logic         rx_ovf,
  output logic         cfg0_hit,
  output logic [639:0] cfg0_data
);
  logic [1:0]  sm_st;
  logic        credit_low, force_ack, bp_nw, crd_proto, crd_ovf;
  logic [15:0] pending;
  logic        drop_data, req_idle, ack_idle, send_idle, send_req, send_ack, replay;
  logic [7:0]  rd_ptr, wr_ptr, tail_ptr, rcv_ptr;
  logic [8:0]  nfree;
  logic        can_send, buf_proto;
  logic [159:0] wr_flit, rd_flit;
  logic [639:0] wr_beat, rd_beat;
  logic        wr_en, wr4_en, is_null, is_retry, tx_step, tx_data_pend;
  logic [9:0]  cons_flits;
  logic        cons_vld, cons_cfg0;
  logic        bcrc_fail, start_retry, start_ack;
  logic        rx_retry_ack, rx_crd_ack, rx_pop_vld, crd_ack_sent;
  logic [15:0] rx_crd_cells;
  logic [7:0]  rx_ack_flits, rx_rcv_ptr_out, local_rcv_ptr;
  logic [7:0]  rx_ack_pend;
  logic [2:0]  req_st, ack_st;

  wire [7:0] rx_ack_add = rx_pop_vld ? 8'd4 : 8'd0;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      rx_ack_pend <= 8'd0;
    else if (port_rst || !link_up)
      rx_ack_pend <= 8'd0;
    else if (crd_ack_sent)
      rx_ack_pend <= rx_ack_add;
    else if (rx_pop_vld && (rx_ack_pend <= 8'd248))
      rx_ack_pend <= rx_ack_pend + 8'd4;
  end

  wire send_crd_ack = bp_nw || (rx_ack_pend >= 8'd32) || ((pending != 16'd0) && !tx_data_pend);
  assign send_idle  = req_idle || ack_idle;

  vibe_dll_sm u_sm (
    .clk(clk), .rst_n(rst_n), .port_rst(port_rst),
    .link_up(link_up), .param_ok(1'b1), .credit_ok(1'b1),
    .dll_error(retry_error || proto_err),
    .state(sm_st), .status_up(status_up), .disabled(disabled)
  );

  vibe_dll_credit u_crd (
    .clk(clk), .rst_n(rst_n), .port_rst(port_rst), .link_up(link_up),
    .grain_n(8'd8),
    .consume_vld(cons_vld), .consume_flits(cons_flits), .is_cfg0(cons_cfg0),
    .credit_ret(rx_pop_vld), .credit_ret_n(16'd1),
    .crd_ack_sent(crd_ack_sent),
    .peer_crd_vld(rx_crd_ack), .peer_crd_cells(rx_crd_cells),
    .pending(pending), .credit_low(credit_low), .force_crd_ack(force_ack),
    .bp_nw(bp_nw), .proto_err(crd_proto), .fc_ovf(crd_ovf)
  );

  vibe_dll_retry_buf u_rbuf (
    .clk(clk), .rst_n(rst_n), .port_rst(port_rst), .link_up(link_up),
    .wr_en(1'b0), .wr4_en(wr4_en), .is_null(is_null), .is_retry(is_retry),
    .wr_flit(wr_flit), .wr_beat(wr_beat),
    .send_size(8'd4), .ack_rel(rx_crd_ack), .rel_size(rx_ack_flits),
    .set_rcv_ptr(start_ack), .rcv_ptr_in(rx_rcv_ptr_out),
    .rd_ptr_i(rd_ptr),
    .rd_flit(rd_flit), .rd_beat(rd_beat),
    .wr_ptr(wr_ptr), .tail_ptr(tail_ptr), .rcv_ptr(rcv_ptr),
    .num_free(nfree), .proto_err(buf_proto), .can_send(can_send)
  );

  vibe_dll_retry_req_sm #(.RETRY_WAIT_CYC(RETRY_WAIT_CYC)) u_req (
    .clk(clk), .rst_n(rst_n), .port_rst(port_rst), .device_rst(device_rst),
    .start_retry(start_retry), .phy_retrain(1'b0), .wait_done_ack(rx_retry_ack),
    .tx_step(tx_step),
    .state(req_st), .drop_data(drop_data), .retrain_req(retrain_req),
    .retry_error(retry_error), .send_idle(req_idle), .send_req(send_req),
    .send_cnt()
  );

  vibe_dll_retry_ack_sm #(.STEP(4)) u_ack (
    .clk(clk), .rst_n(rst_n), .port_rst(port_rst),
    .start_ack(start_ack), .tx_step(tx_step),
    .wr_ptr(wr_ptr), .rcv_ptr(rcv_ptr),
    .state(ack_st), .send_idle(ack_idle), .send_ack(send_ack),
    .replay(replay), .rd_ptr(rd_ptr)
  );

  vibe_dll_tx u_tx (
    .clk(clk), .rst_n(rst_n), .link_up(link_up), .status_up(status_up),
    .credit_low(credit_low), .bp_pending(bp_nw), .drop_data(drop_data),
    .can_send(can_send), .replay(replay),
    .replay_flit(rd_flit), .replay_beat(rd_beat),
    .send_idle(send_idle), .send_req(send_req), .send_ack(send_ack),
    .send_crd_ack(send_crd_ack), .crd_ack_cells(pending),
    .crd_ack_flits(rx_ack_pend), .crd_ack_sent(crd_ack_sent),
    .tx_rcv_ptr(local_rcv_ptr), .tx_rd_ptr(rd_ptr), .tx_wr_ptr(wr_ptr),
    .nw_dll_data(nw_dll_data), .nw_dll_vld(nw_dll_vld), .nw_dll_ready(nw_dll_ready),
    .dll_pcs_data(dll_pcs_data), .dll_pcs_vld(dll_pcs_vld), .dll_pcs_ready(dll_pcs_ready),
    .wr_en(wr_en), .wr4_en(wr4_en), .wr_flit(wr_flit), .wr_beat(wr_beat),
    .is_null(is_null), .is_retry(is_retry), .tx_step(tx_step),
    .tx_data_pend(tx_data_pend),
    .consume_flits(cons_flits), .consume_vld(cons_vld), .consume_cfg0(cons_cfg0)
  );

  vibe_dll_rx u_rx (
    .clk(clk), .rst_n(rst_n), .port_rst(port_rst), .link_up(link_up),
    .fec_fail(fec_fail), .drop_data(drop_data),
    .pcs_dll_data(pcs_dll_data), .pcs_dll_vld(pcs_dll_vld), .pcs_dll_ready(pcs_dll_ready),
    .dll_nw_data(dll_nw_data), .dll_nw_vld(dll_nw_vld), .dll_nw_ready(dll_nw_ready),
    .cfg0_hit(cfg0_hit), .cfg0_data(cfg0_data),
    .bcrc_fail(bcrc_fail), .start_retry(start_retry),
    .rx_ovf(rx_ovf), .start_ack(start_ack),
    .rx_retry_ack(rx_retry_ack), .rx_crd_ack(rx_crd_ack),
    .rx_crd_cells(rx_crd_cells), .rx_ack_flits(rx_ack_flits),
    .rx_rcv_ptr_out(rx_rcv_ptr_out), .local_rcv_ptr(local_rcv_ptr),
    .rx_pop_vld(rx_pop_vld)
  );

  assign proto_err = crd_proto | buf_proto;
  assign fc_ovf    = crd_ovf;
endmodule
