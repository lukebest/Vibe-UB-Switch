# Vibe-UB-Switch testbench

Truth sources: `docs/Vibe-UB-Switch-architecture-spec.md` (AS-0.1), `docs/SPEC.md`,
`docs/UB-DL.md`, `docs/UB-NETWORK.md`.

DUT top: `rtl/top/vibe_ub_switch.sv`.

## Verification flow

All verification runs natively in SystemVerilog with **Icarus Verilog** (`iverilog`/`vvp`),
**Verilator** lint (`--lint-only`), and **Yosys** synthesis checks:

```bash
make -C tb/vibe sim           # suite + 92 units/E2E + top + neg + lint + synth
make -C tb/vibe suite         # fabric + mgmt suite (27 tests)
make -C tb/vibe suite TC=tc_rt10_must_drop
make -C tb/vibe units         # 92 unit and E2E tests (including 7 spec E2E tests)
make -C tb/vibe top           # tc_top_smoke + tc_top_e2e
make -C tb/vibe neg           # scan_absent.sh + scan_official_neg.py
make -C tb/vibe lint          # reports/lint/run_lint.sh (Error- codes=0)
make -C tb/vibe synth         # scripts/synth/check_yosys.sh
```

Note: legacy `pyuvm/` and `pycircuit/` harnesses were removed so all checks drive
the SystemVerilog RTL directly.

## Layout

```
tb/vibe/common/             Shared TB helpers (vibe_tb_defs.svh: LPH, BCRC-30, ICRC-32)
tb/vibe/env/                Fabric harness & 27-case G1/CFG/SAF/FECN suite
tb/vibe/tests/              93 standalone module & E2E SystemVerilog tests (92 in units + tc_top_smoke in top)
tb/vibe/scripts/            Test runners and static negative scanners
reports/lint/               Verilator lint gate
scripts/synth/              Yosys synthesis check gate
```

## Protocol & E2E Coverage

- **FEC & Deskew**: `tc_rs_fec_correct` (RS(128,120) GF(256) T=4/T=2 BM+Chien+Forney),
  `tc_pcs_rx_deskew_real` (0..7 cycle asymmetric lane skew + >7 re-hunt).
- **ICRC & CFG6**: `tc_cna_ep_icrc` (UB-NETWORK §5.3.7 ICRC-32 verify/echo, CCI/LBF mask,
  backpressure, mismatch drop), `tc_cfg6_term_vs_fwd`.
- **Closed-Loop DLL**: `tc_dll_closed_loop` (>128 packet credit conservation via `Crd_Ack`,
  BCRC-30 fault -> `Retry_Req` -> `Retry_Ack` -> 4-flit `u_rbuf` replay, >80B multi-beat).
- **Fabric E2E & Resets**: `tc_fabric_e2e` (multi-VL, multi-port `drop_down_cnt`, 4-tuple
  flow sticky hash, live FECN `LoC=0`, multi-beat VOQ deadlock drain), `tc_port_rst_device_rst`.
- **Full-Chip E2E**: `tc_top_e2e` (Port 0 -> Fabric -> Port 1 forwarding, CFG6 echo & `irq_logic`
  without `u_crd` / `wr_vl` force workarounds).
