// AS-0.1 §8/§14: VOQ 32 flit/VL/egress. Deadlock timeout 1us from enqueue.
module vibe_voq_egr #(
  parameter int DEPTH = 32
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [3:0]   wr_vl,
  input  logic         wr_en,
  input  logic [511:0] wr_data,
  input  logic         wr_sop,
  input  logic         wr_eop,
  output logic         wr_ready,
  input  logic [3:0]   rd_vl,
  input  logic         rd_en,
  output logic [511:0] rd_data,
  output logic         rd_sop,
  output logic         rd_eop,
  output logic [15:0]  nonempty,
  output logic [5:0]   occ_vl0,
  output logic [5:0]   occ_rd,
  output logic         deadlock_drop,
  output logic [31:0]  deadlock_cnt
);
  `include "vibe_ub_params.vh"

  logic [511:0] mem  [0:(16*DEPTH)-1];
  logic         sopm [0:(16*DEPTH)-1];
  logic         eopm [0:(16*DEPTH)-1];
  logic [5:0]   wptr [0:15];
  logic [5:0]   rptr [0:15];
  logic [15:0]  cyc_cnt;
  logic [15:0]  head_expired;
  logic [15:0]  drop_pkt;
  logic [15:0]  dl_hit;
  logic [4:0]   dl_inc;
  integer       v;

  wire [5:0] occ = wptr[wr_vl] - rptr[wr_vl];
  assign wr_ready = occ < DEPTH[5:0];
  assign rd_data  = mem[{rd_vl, rptr[rd_vl][4:0]}];
  assign rd_sop   = (wptr[rd_vl] != rptr[rd_vl]) ? sopm[{rd_vl, rptr[rd_vl][4:0]}] : 1'b0;
  assign rd_eop   = (wptr[rd_vl] != rptr[rd_vl]) ? eopm[{rd_vl, rptr[rd_vl][4:0]}] : 1'b0;
  assign occ_vl0  = wptr[0] - rptr[0];
  assign occ_rd   = wptr[rd_vl] - rptr[rd_vl];

  always @* begin
    dl_inc = 5'd0;
    for (v = 0; v < 16; v = v + 1) begin
      nonempty[v] = (wptr[v] != rptr[v]) && !drop_pkt[v];
      dl_hit[v]   = !drop_pkt[v] && (wptr[v] != rptr[v]) &&
                    !(rd_en && (rd_vl == v[3:0])) &&
                    head_expired[v];
      dl_inc      = dl_inc + {4'd0, dl_hit[v]};
    end
  end

  always @(posedge clk) begin
    if (wr_en && wr_ready) begin
      mem[{wr_vl, wptr[wr_vl][4:0]}]  <= wr_data;
      sopm[{wr_vl, wptr[wr_vl][4:0]}] <= wr_sop;
      eopm[{wr_vl, wptr[wr_vl][4:0]}] <= wr_eop;
    end
  end

  genvar gv;
  generate
    for (gv = 0; gv < 16; gv = gv + 1) begin : g_ts
      logic [15:0] ts [0:DEPTH-1];
      always @(posedge clk) begin
        if (wr_en && wr_ready && (wr_vl == gv[3:0]))
          ts[wptr[gv][4:0]] <= cyc_cnt;
      end
      wire [15:0] head_age = cyc_cnt - ts[rptr[gv][4:0]];
      assign head_expired[gv] = (head_age >= VIBE_US_CYC[15:0]);
    end
  endgenerate

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cyc_cnt       <= 16'd0;
      deadlock_drop <= 1'b0;
      deadlock_cnt  <= 32'd0;
      drop_pkt      <= 16'd0;
      for (v = 0; v < 16; v = v + 1) begin
        wptr[v] <= 6'd0;
        rptr[v] <= 6'd0;
      end
    end else begin
      cyc_cnt       <= cyc_cnt + 16'd1;
      deadlock_drop <= (dl_inc != 5'd0);
      if (dl_inc != 5'd0)
        deadlock_cnt <= deadlock_cnt + {27'd0, dl_inc};

      if (wr_en && wr_ready)
        wptr[wr_vl] <= wptr[wr_vl] + 6'd1;

      for (v = 0; v < 16; v = v + 1) begin
        if (drop_pkt[v]) begin
          if (wptr[v] != rptr[v]) begin
            rptr[v] <= rptr[v] + 6'd1;
            if (eopm[{v[3:0], rptr[v][4:0]}])
              drop_pkt[v] <= 1'b0;
          end else begin
            drop_pkt[v] <= 1'b0;
          end
        end else if (dl_hit[v]) begin
          rptr[v] <= rptr[v] + 6'd1;
          if (!eopm[{v[3:0], rptr[v][4:0]}])
            drop_pkt[v] <= 1'b1;
        end else if (rd_en && (rd_vl == v[3:0]) && (wptr[v] != rptr[v])) begin
          rptr[v] <= rptr[v] + 6'd1;
        end
      end
    end
  end
endmodule
