// AS-0.1 §8: output queued, ingress RR on conflict, one full packet per grant.
// Down ports get no data DLLDP. Mgmt bypass does not enter xbar.
module vibe_xbar (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [3:0]   status_up,
  input  logic [511:0] in_data [0:3],
  input  logic [3:0]   in_vld,
  input  logic [3:0]   in_sop,
  input  logic [3:0]   in_eop,
  input  logic [1:0]   in_dst [0:3],
  output logic [3:0]   in_ready,
  output logic [511:0] out_data [0:3],
  output logic [3:0]   out_vld,
  output logic [3:0]   out_sop,
  output logic [3:0]   out_eop,
  input  logic [3:0]   out_ready
);
  logic [1:0]   lock [0:3];
  logic         locked [0:3];
  logic [1:0]   rr [0:3];
  integer       e, i;
  logic [3:0]   req;
  logic [1:0]   win;
  logic [3:0]   cand_vld;
  logic [1:0]   cand_src [0:3];
  logic         found;
  logic [511:0] out_data_r [0:3];

  assign out_data[0] = out_data_r[0];
  assign out_data[1] = out_data_r[1];
  assign out_data[2] = out_data_r[2];
  assign out_data[3] = out_data_r[3];

  // Candidate grant is independent of out_ready so VOQ wr_vl (from
  // out_data/out_sop) cannot combo-loop with wr_ready (UNOPTFLAT xb_r).
  // Accept (out_vld / in_ready) still requires out_ready — same fire.
  always @* begin
    // Full combo defaults: req/win/found were only written on the unlocked-up
    // path, so Verilator inferred LATCH.
    req   = 4'd0;
    win   = 2'd0;
    found = 1'b0;
    for (e = 0; e < 4; e = e + 1) begin
      out_data_r[e] = 512'd0;
      out_sop[e]    = 1'b0;
      out_eop[e]    = 1'b0;
      cand_vld[e]   = 1'b0;
      cand_src[e]   = 2'd0;
    end
    for (e = 0; e < 4; e = e + 1) begin
      req   = 4'd0;
      win   = 2'd0;
      found = 1'b0;
      if (!status_up[e]) begin
        // Down ports get no data DLLDP
      end else if (locked[e]) begin
        if (in_vld[lock[e]] && in_dst[lock[e]] == e[1:0]) begin
          out_data_r[e] = in_data[lock[e]];
          out_sop[e]    = in_sop[lock[e]];
          out_eop[e]    = in_eop[lock[e]];
          cand_vld[e]   = 1'b1;
          cand_src[e]   = lock[e];
        end
      end else begin
        for (i = 0; i < 4; i = i + 1)
          if (in_vld[i] && in_dst[i] == e[1:0]) req[i] = 1'b1;
        win = rr[e];
        for (i = 0; i < 4; i = i + 1) begin
          if (!found) begin
            if (req[win]) begin
              out_data_r[e] = in_data[win];
              out_sop[e]    = in_sop[win];
              out_eop[e]    = in_eop[win];
              cand_vld[e]   = 1'b1;
              cand_src[e]   = win;
              found         = 1'b1;
            end else
              win = win + 2'd1;
          end
        end
      end
    end
  end

  always @* begin
    for (e = 0; e < 4; e = e + 1) begin
      in_ready[e] = 1'b0;
      out_vld[e]  = 1'b0;
    end
    for (e = 0; e < 4; e = e + 1) begin
      if (cand_vld[e] && out_ready[e]) begin
        out_vld[e]            = 1'b1;
        in_ready[cand_src[e]] = 1'b1;
      end
    end
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (e = 0; e < 4; e = e + 1) begin
        lock[e]   <= 2'd0;
        locked[e] <= 1'b0;
        rr[e]     <= 2'd0;
      end
    end else begin
      for (e = 0; e < 4; e = e + 1) begin
        if (out_vld[e] && out_ready[e]) begin
          if (out_eop[e]) begin
            locked[e] <= 1'b0;
            rr[e]     <= cand_src[e] + 2'd1;
          end else begin
            locked[e] <= 1'b1;
            lock[e]   <= cand_src[e];
          end
        end
      end
    end
  end
endmodule
