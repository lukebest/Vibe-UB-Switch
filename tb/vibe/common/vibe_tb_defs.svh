// Vibe-UB-Switch TB helpers (AS-0.1 + FS-0.2.3 G1).
// Header bit layout matches rtl/common/vibe_ub_fn.vh only — not old tb/.
// No include-guard: Icarus treats `define as compilation-unit global, so a
// guard would skip the second module that includes this file.

`include "vibe_ub_fn.vh"
`include "vibe_ub_params.vh"

// cfg_wr_cmd is 4 bits (AS-0.1.2 §10 / PR21). 0–5 as named; 6–15 ignore
// (irq_clr still pulses). No cfg_rd_* pin. Port Reset (cmd=3) is W1C:
// data[0]==1 starts that port; data[0]==0 must not reset. CFG6 packing 未知.
localparam [3:0] VIBE_TB_CMD_CNA     = 4'd0;
localparam [3:0] VIBE_TB_CMD_ROUTE   = 4'd1;
localparam [3:0] VIBE_TB_CMD_DEFAULT = 4'd2;
localparam [3:0] VIBE_TB_CMD_PORTRST = 4'd3;
localparam [3:0] VIBE_TB_CMD_DEVRST  = 4'd4;
localparam [3:0] VIBE_TB_CMD_LMSMGO  = 4'd5;
localparam [3:0] VIBE_TB_CMD_NOPCLR  = 4'd7; // ignored opcode; still irq_clr
localparam [31:0] VIBE_TB_PORTRST_W1C = 32'd1; // data[0]==1
localparam [31:0] VIBE_TB_PORTRST_NOP = 32'd0; // data[0]==0 must not reset

// LPH PLENGTH for N declared flits (nblk=1, lastn=N) — 1 beat if N<=4.
function automatic [13:0] vibe_tb_plen_nflit;
  input integer n;
  integer lastn;
  begin
    lastn = (n < 1) ? 1 : n;
    if (lastn > 32) lastn = 32;
    vibe_tb_plen_nflit = {4'd0, lastn[4:0] - 5'd1, 5'd0};
  end
endfunction

// Legal max 4300 B = 215 flits: nblk=7 lastn=23 → {6,22,0}.
function automatic [13:0] vibe_tb_plen_4300;
  begin
    vibe_tb_plen_4300 = {4'd6, 5'd22, 5'd0};
  end
endfunction

// Oversize declared length: nblk=7, lastn=32 → 224 flits * 20 = 4480 B > 4300.
function automatic [13:0] vibe_tb_plen_oversize;
  begin
    vibe_tb_plen_oversize = {4'd6, 5'd31, 5'd0};
  end
endfunction

// Undersize attempt: nblk/lastn fields zero (clamped to 1 flit / 20 B in RTL).
function automatic [13:0] vibe_tb_plen_min_try;
  begin
    vibe_tb_plen_min_try = 14'd0;
  end
endfunction

function automatic [159:0] vibe_tb_mk_flit;
  input [3:0]  cfg;
  input [1:0]  rt;
  input [3:0]  vl;
  input [15:0] scna;
  input [15:0] dcna;
  input [13:0] plen;
  input [15:0] cci;
  input [7:0]  lbf;
  input [2:0]  nlp;
  input [7:0]  opc;
  reg   [159:0] f;
  begin
    f          = 160'd0;
    f[11:8]    = cfg;
    f[23:22]   = rt;
    f[0]       = vl[0];
    f[15:13]   = vl[3:1];
    f[21:16]   = plen[13:8];
    f[31:24]   = plen[7:0];
    f[47:32]   = scna;
    f[63:48]   = dcna;
    f[79:64]   = cci;
    f[87:80]   = lbf;
    f[95:93]   = nlp;
    f[103:96]  = opc; // cna_ep opcode slot (AS-0.1 §9)
    vibe_tb_mk_flit = f;
  end
endfunction

// Overlay B NW/fabric beat: SOP LPH is [511:352]; [351:0] is payload.
// Not {flit0, 480'd0} (old 640) and not README DCNA=[511:496].
function automatic [511:0] vibe_tb_mk_beat;
  input [159:0] flit0;
  begin
    vibe_tb_mk_beat = {flit0, 352'd0};
  end
endfunction

// DLL↔PCS is still 640 (4×160) with BCRC-30 in [29:0]. Do not use on fabric/NW pins.
function automatic [639:0] vibe_tb_mk_pcs_beat;
  input [159:0] flit0;
  reg   [29:0]  crc;
  begin
    crc = vibe_crc30_beat608(flit0, 160'd0, 160'd0, 128'd0);
    vibe_tb_mk_pcs_beat = {flit0, 160'd0, 160'd0, 128'd0, 2'b00, crc};
  end
endfunction

function automatic [639:0] vibe_tb_mk_pcs_beat4;
  input [159:0] f0;
  input [159:0] f1;
  input [159:0] f2;
  input [127:0] f3_hi;
  reg   [29:0]  crc;
  begin
    crc = vibe_crc30_beat608(f0, f1, f2, f3_hi);
    vibe_tb_mk_pcs_beat4 = {f0, f1, f2, f3_hi, 2'b00, crc};
  end
endfunction

function automatic [7:0] vibe_tb_beat_byte;
  input [511:0] beat;
  input integer bi;
  begin
    if (bi < 20)
      vibe_tb_beat_byte = beat[352 + 8*bi +: 8];
    else if (bi < 40)
      vibe_tb_beat_byte = beat[192 + 8*(bi - 20) +: 8];
    else if (bi < 60)
      vibe_tb_beat_byte = beat[32 + 8*(bi - 40) +: 8];
    else
      vibe_tb_beat_byte = 8'd0;
  end
endfunction

function automatic [31:0] vibe_tb_icrc32_cfg6;
  input [511:0] beat;
  integer       raw_len, cur_len, bi, k;
  reg [31:0]    c;
  reg [7:0]     raw_b, mask_b, br;
  begin
    raw_len = vibe_pkt_bytes(vibe_nw512_flit0(beat));
    cur_len = (raw_len > 60) ? 60 : ((raw_len < 20) ? 20 : raw_len);
    c = 32'hFFFF_FFFF;
    for (bi = 4; bi <= cur_len - 5; bi = bi + 1) begin
      raw_b  = vibe_tb_beat_byte(beat, bi);
      mask_b = (bi == 8 || bi == 9 || bi == 10) ? 8'hFF : raw_b;
      br     = vibe_rev8(mask_b);
      for (k = 0; k < 8; k = k + 1) begin
        if (c[31] ^ br[7 - k])
          c = {c[30:0], 1'b0} ^ VIBE_ICRC_POLY;
        else
          c = {c[30:0], 1'b0};
      end
    end
    vibe_tb_icrc32_cfg6 = ~vibe_rev32(c);
  end
endfunction

function automatic [511:0] vibe_tb_with_cfg6_icrc;
  input [511:0] beat;
  integer       raw_len, cur_len, i;
  reg [31:0]    icrc;
  reg [511:0]   out_b;
  reg [7:0]     bval;
  begin
    raw_len = vibe_pkt_bytes(vibe_nw512_flit0(beat));
    cur_len = (raw_len > 60) ? 60 : ((raw_len < 20) ? 20 : raw_len);
    out_b   = beat;
    icrc    = vibe_tb_icrc32_cfg6(beat);
    for (i = 0; i < 4; i = i + 1) begin
      bval = icrc[8*i +: 8];
      if ((cur_len - 4 + i) < 20)
        out_b[352 + 8*(cur_len - 4 + i) +: 8] = bval;
      else if ((cur_len - 4 + i) < 40)
        out_b[192 + 8*(cur_len - 4 + i - 20) +: 8] = bval;
      else
        out_b[32 + 8*(cur_len - 4 + i - 40) +: 8] = bval;
    end
    vibe_tb_with_cfg6_icrc = out_b;
  end
endfunction

function automatic [511:0] vibe_tb_mk_cfg6_beat;
  input [159:0] flit0;
  begin
    vibe_tb_mk_cfg6_beat = vibe_tb_with_cfg6_icrc({flit0, 352'd0});
  end
endfunction

// Overlay B: ceil(packet_bytes / 64), matching vibe_nw512_decl_beats.
function automatic integer vibe_tb_decl_beats;
  input [13:0] plen;
  integer dflits, bytes;
  begin
    dflits = vibe_decl_flits(plen);
    bytes  = dflits * 20;
    vibe_tb_decl_beats = (bytes + 63) >> 6;
    if (vibe_tb_decl_beats < 1) vibe_tb_decl_beats = 1;
  end
endfunction
