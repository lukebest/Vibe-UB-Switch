// AS-0.1 §12: retry_buf depth 256 FS-must. Null and Retry blocks do not enter.
// NumFreeBuf+ReleaseSize>256 → DL Protocol Error.
module vibe_dll_retry_buf (
  input  logic         clk,
  input  logic         rst_n,
  input  logic         port_rst,
  input  logic         link_up,
  input  logic         wr_en,
  input  logic         wr4_en,
  input  logic         is_null,
  input  logic         is_retry,
  input  logic [159:0] wr_flit,
  input  logic [639:0] wr_beat,
  input  logic [7:0]   send_size,
  input  logic         ack_rel,
  input  logic [7:0]   rel_size,
  input  logic         set_rcv_ptr,
  input  logic [7:0]   rcv_ptr_in,
  input  logic [7:0]   rd_ptr_i,
  output logic [159:0] rd_flit,
  output logic [639:0] rd_beat,
  output logic [7:0]   wr_ptr,
  output logic [7:0]   tail_ptr,
  output logic [7:0]   rcv_ptr,
  output logic [8:0]   num_free,
  output logic         proto_err,
  output logic         can_send
);
  `include "vibe_ub_params.vh"

  logic [159:0] mem [0:255];
  logic [7:0]   wrp, tail, rcv;
  logic [8:0]   freeb;

  assign wr_ptr   = wrp;
  assign tail_ptr = tail;
  assign rcv_ptr  = rcv;
  assign num_free = freeb;
  assign can_send = (freeb >= {1'b0, send_size});
  assign rd_flit  = mem[rd_ptr_i];
  assign rd_beat  = {mem[rd_ptr_i],
                     mem[rd_ptr_i + 8'd1],
                     mem[rd_ptr_i + 8'd2],
                     mem[rd_ptr_i + 8'd3]};

  wire do_wr4 = wr4_en && !is_null && !is_retry && (freeb >= 9'd4);
  wire do_wr1 = !do_wr4 && wr_en && !is_null && !is_retry && can_send;
  wire [8:0] wr_dec  = do_wr4 ? 9'd4 : (do_wr1 ? 9'd1 : 9'd0);
  wire [8:0] rel_inc = ack_rel ? {1'b0, rel_size} : 9'd0;
  wire [9:0] next_free_chk = {1'b0, freeb} - {1'b0, wr_dec} + {1'b0, rel_inc};

  always @(posedge clk) begin
    if (!port_rst && link_up) begin
      if (do_wr4) begin
        mem[wrp]        <= wr_beat[639:480];
        mem[wrp + 8'd1] <= wr_beat[479:320];
        mem[wrp + 8'd2] <= wr_beat[319:160];
        mem[wrp + 8'd3] <= wr_beat[159:0];
      end else if (do_wr1) begin
        mem[wrp] <= wr_flit;
      end
    end
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wrp       <= 8'd0;
      tail      <= 8'd0;
      rcv       <= 8'd0;
      freeb     <= 9'd256;
      proto_err <= 1'b0;
    end else if (port_rst || !link_up) begin
      wrp       <= 8'd0;
      tail      <= 8'd0;
      rcv       <= 8'd0;
      freeb     <= 9'd256;
    end else begin
      if (do_wr4) begin
        wrp <= wrp + 8'd4;
      end else if (do_wr1) begin
        wrp <= wrp + 8'd1;
      end

      if (set_rcv_ptr)
        rcv <= rcv_ptr_in;
      else if (ack_rel && (next_free_chk <= 10'd256))
        rcv <= tail + rel_size;

      if (ack_rel && (next_free_chk > 10'd256)) begin
        proto_err <= 1'b1;
        freeb     <= freeb - wr_dec;
      end else begin
        freeb     <= next_free_chk[8:0];
        if (ack_rel)
          tail <= tail + rel_size;
      end
    end
  end
endmodule
