// AS-0.1 §8: VL scheduling RR among non-empty VOQs of an egress; FCFS within VL. No SL.
module vibe_vl_rr (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [15:0] nonempty,
  input  logic        grant,
  output logic [3:0]  vl_sel,
  output logic        valid
);
  logic [3:0] rr;
  logic [3:0] pick;
  integer     n;
  logic [3:0] p;
  logic       found;

  always @* begin
    valid = |nonempty;
    pick  = rr;
    p     = rr;
    found = 1'b0;
    for (n = 0; n < 16; n = n + 1) begin
      if (!found) begin
        if (nonempty[p]) begin
          pick  = p;
          found = 1'b1;
        end else
          p = p + 4'd1;
      end
    end
    vl_sel = pick;
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) rr <= 4'd0;
    else if (grant && valid) rr <= vl_sel + 4'd1;
  end
endmodule
