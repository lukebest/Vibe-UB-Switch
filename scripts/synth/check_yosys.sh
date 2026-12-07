#!/usr/bin/env bash
# Yosys synthesis check across all Yosys-0.33-compatible RTL hierarchies.
# Note: The 4 unpacked-array-port wrapper modules (vibe_fabric, vibe_xbar,
# vibe_cna_ep, vibe_mgmt) and top wrapper vibe_ub_switch are covered by
# Verilator lint and full-chip Icarus simulation.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RTL="$ROOT/rtl"

check1() {
  local top="$1"
  shift
  yosys -q -p "read_verilog -sv -I$RTL/common $*; hierarchy -check -top $top; proc; opt_clean; check"
  echo "PASS yosys $top"
}

check1 vibe_port \
  "$RTL/cdc/vibe_sync2.sv" "$RTL/cdc/vibe_afifo.sv" "$RTL/cdc/vibe_rst_sync.sv" \
  "$RTL/cdc/vibe_gear_160_128.sv" "$RTL/cdc/vibe_gear_128_160.sv" \
  "$RTL/pma/vibe_pma_bnd.sv" \
  "$RTL/pcs/vibe_ebch16.sv" "$RTL/pcs/vibe_pcs_scramble.sv" \
  "$RTL/pcs/vibe_pcs_tx_amctl.sv" "$RTL/pcs/vibe_pcs_tx_pack.sv" \
  "$RTL/pcs/vibe_pcs_tx_cw2beat.sv" "$RTL/pcs/vibe_rs128_120_enc.sv" \
  "$RTL/pcs/vibe_pcs_tx_fec.sv" "$RTL/pcs/vibe_pcs_tx_g1.sv" \
  "$RTL/pcs/vibe_pcs_tx.sv" \
  "$RTL/pcs/vibe_pcs_rx_amctl_lock.sv" "$RTL/pcs/vibe_pcs_rx_deskew.sv" \
  "$RTL/pcs/vibe_pcs_rx_unpack.sv" "$RTL/pcs/vibe_rs128_120_dec.sv" \
  "$RTL/pcs/vibe_pcs_rx_fec.sv" "$RTL/pcs/vibe_pcs_rx.sv" \
  "$RTL/lmsm/vibe_lmsm.sv" \
  "$RTL/dll/vibe_bcrc.sv" "$RTL/dll/vibe_dll_sm.sv" \
  "$RTL/dll/vibe_dll_credit.sv" "$RTL/dll/vibe_dll_retry_buf.sv" \
  "$RTL/dll/vibe_dll_retry_req_sm.sv" "$RTL/dll/vibe_dll_retry_ack_sm.sv" \
  "$RTL/dll/vibe_dll_tx.sv" "$RTL/dll/vibe_dll_rx.sv" \
  "$RTL/dll/vibe_dll.sv" \
  "$RTL/nw/vibe_nw_adapt.sv" \
  "$RTL/port/vibe_port.sv"

check1 vibe_saf_ing   "$RTL/fabric/vibe_saf_ing.sv"
check1 vibe_route_lu  "$RTL/fabric/vibe_route_lu.sv"
check1 vibe_port_sel  "$RTL/fabric/vibe_port_sel.sv"
check1 vibe_voq_egr   "$RTL/fabric/vibe_voq_egr.sv"
check1 vibe_vl_rr     "$RTL/fabric/vibe_vl_rr.sv"
check1 vibe_fecn_mark "$RTL/fabric/vibe_fecn_mark.sv"
check1 vibe_icrc      "$RTL/nw/vibe_icrc.sv"
check1 vibe_cfg_space "$RTL/mgmt/vibe_cfg_space.sv"
check1 vibe_irq_agg   "$RTL/mgmt/vibe_irq_agg.sv"
check1 vibe_rst_ctl   "$RTL/mgmt/vibe_rst_ctl.sv"
check1 vibe_mgmt_byp  "$RTL/mgmt/vibe_mgmt_byp.sv"

echo "PASS yosys all targets"
