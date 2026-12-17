# APB4 Slave FSM

## 1. Overview

`apb_slave` implements the APB transfer state machine: it decodes the 
two-phase handshake (`PSEL` setup, `PENABLE` access), counts configurable 
wait states, and produces the register-side control signals (`O_REG_ADDR`, 
`O_REG_WR`, `O_REG_RD`, …) that `apb2reg` consumes.

## 2. Key Features

1. Full APB4 two-phase handshake (SETUP + ACCESS) per ARM IHI 0024C.
2. Configurable wait-state counters for read (`p_rd_wait`) and write (`p_wr_wait`).
3. Dual completion mode: counter mode (`p_use_ack = 0`) or register ACK mode (`p_use_ack = 1`).
4. Byte-strobe aware write data filtering (`I_PSTRB` → `O_REG_WR_DATA`).
5. APB error reporting via `PSLVERR` with sticky error flag (`err_d`).
6. Held-level PREADY (ARM APB style) — re-arms at next SETUP, not a pulse.

## 3. APB Protocol

| Phase | PSEL | PENABLE | PREADY | Note |
|---|---|---|---|---|
| IDLE | 0 | 0 | 0 | No transfer. |
| SETUP | 1 | 0 | 0 | Address and write data are sampled at the PSEL rising edge. |
| ACCESS | 1 | 1 | 0 → 1 | Wait-state counter counts up to `p_wr_wait` / `p_rd_wait`. |

## 4. Timing

### 4.1 Counter mode (`p_use_ack = 0`)

![APB4 write transfer — counter mode](../diagrams/export/FIG02_apb_transfer.png)

*APB4 write transfer — counter mode (`p_use_ack = 0`, `p_wr_wait = 2`). 
`O_REG_WR` is a 1-cycle pulse at the start of ACCESS; `PREADY` rises when 
the wait counter reaches its target and is held until the next SETUP phase.*

### 4.2 ACK mode (`p_use_ack = 1`)

![APB4 write transfer — ACK mode](../diagrams/export/FIG03_apb_transfer_ack.png)

*APB4 write transfer — ACK mode (`p_use_ack = 1`). `O_REG_WR` is held high 
for the whole ACCESS phase; `PREADY` rises one cycle after the register-side 
`I_REG_ACK` and is held until the next SETUP phase.*

## 5. Parameters

| Parameter | Default | Description |
|---|---|---|
| p_use_ack | 0 | 0: PREADY from wait-state timing; 1: PREADY from register ACK (I_REG_ACK). Configured 1'h1 in uart_top (ACK mode). |
| p_wr_wait | 4'h0 | Write wait cycles during the access phase (used only when p_use_ack = 0). Configured 4'h0 in uart_top. |
| p_rd_wait | 4'h1 | Read wait cycles during the access phase (used only when p_use_ack = 0). Configured 4'h1 in uart_top. |

## 6. Port List

### Clock & Reset

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| I_PCLK | IN | — | APB | — | APB clock. |
| I_PRESET | IN | — | APB | LOW | APB reset, active low. |

### APB Master Interface

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| I_PADDR | IN | [31:0] | APB | — | APB address, sampled at the PSEL rising edge. |
| I_PPROT | IN | [2:0] | APB | — | APB protection; unused by this module. |
| I_PSEL | IN | — | APB | — | APB module select. |
| I_PENABLE | IN | — | APB | — | APB enable (access phase). |
| I_PWRITE | IN | — | APB | — | APB write (1) / read (0). |
| I_PWDATA | IN | [31:0] | APB | — | APB write data, sampled at the write setup edge. |
| I_PSTRB | IN | [3:0] | APB | — | APB byte strobes; used to byte-filter write data. |

### Register Interface (from apb2reg)

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| I_REG_RD_DATA | IN | [31:0] | APB | — | Read data from the register block, forwarded to O_PRDATA. |
| I_REG_ACK | IN | — | APB | — | Register access acknowledge (used when p_use_ack=1). |
| I_REG_ERR | IN | — | APB | — | Register decode error, reported on O_PSLVERR. |

### APB Outputs

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| O_PREADY | OUT | — | APB | — | APB ready. Held high from the ready point until the next transfer's SETUP begins (level, not a pulse). |
| O_PRDATA | OUT | [31:0] | APB | — | APB read data (registered). |
| O_PSLVERR | OUT | — | APB | — | APB slave error, held until the access completes. |

### Register Interface (to apb2reg)

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| O_REG_ADDR | OUT | [31:0] | APB | — | Registered address for the register block. |
| O_REG_WR | OUT | — | APB | — | Register write request. |
| O_REG_RD | OUT | — | APB | — | Register read request. |
| O_REG_WR_DATA | OUT | [31:0] | APB | — | Registered write data (byte-filtered by I_PSTRB). |
| O_REG_ERR_ACK | OUT | — | APB | — | Access-done pulse (PENABLE & PREADY) to clear the error flag. |

## 7. Operation Principle

The module **does not use an FSM/state register**. All behavior is described 
by parallel `always` blocks. Instead of inferring the phase from 
`I_PSEL`/`I_PENABLE`, the module uses the following **combinational decode 
signals** as control conditions:

### Input decode signals

| Signal | Condition | Meaning |
|---|---|---|
| `w_psel` | `I_PSEL & ~I_PENABLE` | In the SETUP phase. |
| `w_penable` | `I_PSEL & I_PENABLE` | In the ACCESS phase. |
| `w_penable_pos` | `w_penable & ~r_penable` | First ACCESS cycle (rising edge of PENABLE). `r_penable` is the registered version of `w_penable`. |
| `w_pwrite` | `I_PWRITE & I_PENABLE` | Write access in the ACCESS phase. |
| `w_pread` | `~I_PWRITE & I_PENABLE` | Read access in the ACCESS phase. |
| `w_pdone` | `I_PENABLE & O_PREADY` | Access completes in this cycle. |

### 7.1 Internal flags and counters

| Internal signal | Type | Meaning |
|---|---|---|
| `wr_d` | flag (reg) | Latches `I_PWRITE` at `w_psel`. |
| `r_reg_addr` | reg [31:0] | Latches `I_PADDR` at `w_psel`; drives `O_REG_ADDR`. |
| `r_reg_wr_data` | reg [31:0] | Write data latched at `w_psel` when write; byte-filtered by `I_PSTRB`. Not updated on reads. |
| `wait_cnt` | counter (reg [3:0]) | Counts up during ACCESS until `wait_cnt >= wait_target`; then **stops counting** (holds its value, no roll-over). Reset to 0 at `w_psel` or `w_pdone`. |
| `w_wait_target` | combinational value [3:0] | `wr_d ? p_wr_wait : p_rd_wait`. |
| `w_wait_done` | flag (wire) | `wait_cnt >= w_wait_target`. Combinational, not registered. |
| `r_pready` | flag (reg) | Counter-mode PREADY. Set when `w_wait_done`; cleared at `w_psel` (new transfer re-arm). |
| `r_ack_ready` | flag (reg) | ACK-mode PREADY. Set when `I_REG_ACK`; cleared at `w_psel` (new transfer re-arm). |
| `r_slv_err` | flag (reg) | Holds `O_PSLVERR` from `I_REG_ERR` until `w_pdone`. |

**Wait-state counter behavior:**

- Reset to 0 at `w_psel` (SETUP) or `w_pdone` (completion).
- During ACCESS with `p_use_ack = 0`: increments only while `wait_cnt < w_wait_target`. Once `wait_cnt >= w_wait_target`, counting **stops** (the counter holds its value — no roll-over, no auto-reset).
- During ACCESS with `p_use_ack = 1`: **counting is disabled entirely** (counter stays at 0).
- `w_wait_done` is the combinational comparison `wait_cnt >= w_wait_target`.

![Wait-state counter operation](../diagrams/export/FIG04_wait_counter.png)

*Wait-state counter operation (`p_wr_wait = 2`). The counter increments 
during ACCESS and stops when it reaches `wait_target`; `wait_done` is a 
combinational flag (`wait_cnt >= wait_target`) and `PREADY` rises at that 
point. The counter is reset to 0 at SETUP or at completion (`w_pdone`), 
while `PREADY` remains held until the next SETUP.*

### 7.2 Write access (`w_pwrite = 1`)

**Latched at `w_psel`:**

- `r_reg_addr` ← `I_PADDR` (drives `O_REG_ADDR`).
- `wr_d` ← 1.
- `r_reg_wr_data` ← `I_PWDATA` **byte-filtered by `I_PSTRB`**:

    ```verilog
    O_REG_WR_DATA[ 7: 0] <= I_PSTRB[0] ? I_PWDATA[ 7: 0] : O_REG_WR_DATA[ 7: 0];
    O_REG_WR_DATA[15: 8] <= I_PSTRB[1] ? I_PWDATA[15: 8] : O_REG_WR_DATA[15: 8];
    O_REG_WR_DATA[23:16] <= I_PSTRB[2] ? I_PWDATA[23:16] : O_REG_WR_DATA[23:16];
    O_REG_WR_DATA[31:24] <= I_PSTRB[3] ? I_PWDATA[31:24] : O_REG_WR_DATA[31:24];
    ```
- Bytes with strobe = 0 keep their previous value; `I_PSTRB = 4'h0` keeps everything unchanged; `I_PSTRB = 4'hF` = `I_PWDATA`.
- `r_reg_wr_data` is **not updated on read transfers** (stays at its previous value).

**During ACCESS (`w_penable = 1`, `wr_d = 1`):**

- Counter mode (`p_use_ack = 0`):
  - `w_wait_target = p_wr_wait` (default `4'h0`).
  - `wait_cnt` increments until `wait_cnt >= p_wr_wait`, then stops.
  - `O_REG_WR` = **1-cycle pulse** at `w_penable_pos & I_PWRITE`.
- ACK mode (`p_use_ack = 1`):
  - `wait_cnt` stays at 0 (counting disabled).
  - `O_REG_WR` = **level 1**, set at `w_penable_pos & I_PWRITE`, cleared at `w_pdone`.

**Access completion (`w_pdone = 1`):**

- Counter mode: `O_PREADY` rises when `w_wait_done` is true and is **held at 1** afterwards (level, not a pulse).
- ACK mode: `O_PREADY` rises one cycle after `I_REG_ACK` (registered) and is **held at 1** afterwards.
- In both modes `O_PREADY` stays asserted through the completion and the following idle cycle, and re-arms (drops to 0) **at the next transfer's SETUP** (`w_psel`), matching the ARM APB FSM style.
- `O_REG_ERR_ACK` issues a 1-cycle pulse (see 7.4).
- `O_PRDATA` is not updated (write transfer).
- `O_PSLVERR` follows `r_slv_err` (see 7.4).

### 7.3 Read access (`w_pread = 1`)

**Latched at `w_psel`:**

- `r_reg_addr` ← `I_PADDR` (drives `O_REG_ADDR`).
- `wr_d` ← 0.
- `r_reg_wr_data` is **not updated** on reads (stays at its previous value).

**During ACCESS (`w_penable = 1`, `wr_d = 0`):**

- Counter mode (`p_use_ack = 0`):
  - `w_wait_target = p_rd_wait` (default `4'h1`).
  - `wait_cnt` increments until `wait_cnt >= p_rd_wait`, then stops.
  - `O_REG_RD` = **1-cycle pulse** at `w_penable_pos & ~I_PWRITE`.
- ACK mode (`p_use_ack = 1`):
  - `wait_cnt` stays at 0.
  - `O_REG_RD` = **level 1**, set at `w_penable_pos & ~I_PWRITE`, cleared at `w_pdone`.

**Access completion (`w_pdone = 1`):**

- Counter mode: `O_PREADY` rises when `w_wait_done` is true and is **held at 1** afterwards.
- ACK mode: `O_PREADY` rises one cycle after `I_REG_ACK` (registered) and is **held at 1** afterwards.
- In both modes `O_PREADY` re-arms at the next SETUP (`w_psel`).
- `O_PRDATA` (`r_reg_rd_data`) latches `I_REG_RD_DATA` **whenever `O_REG_RD = 1`** — in counter mode this is a single cycle (the pulse); in ACK mode this is every cycle while `O_REG_RD` is held high.
- `O_REG_ERR_ACK` issues a 1-cycle pulse (see 7.4).
- `O_PSLVERR` follows `r_slv_err` (see 7.4).

### 7.4 Error handling

**Error source:** `I_REG_ERR` from `apb2reg` (address decode failure).

![Error handling timing](../diagrams/export/FIG05_error_handling.png)

*Error handling timing. `I_REG_ERR` is captured into `r_slv_err` and driven 
on `PSLVERR` for the rest of the ACCESS phase. At completion (`w_pdone`), 
`O_REG_ERR_ACK` pulses to clear the register-side error flag and `r_slv_err` 
deasserts.*

**Error capture:**

- When `w_penable = 1` and `I_REG_ERR = 1`: `r_slv_err` ← 1.
- `O_PSLVERR` ← `r_slv_err`, **held** throughout the ACCESS phase until `w_pdone` (not cleared in between).

**Clearing the error flag:**

- `w_pdone = I_PENABLE & O_PREADY` is a 1-cycle pulse in the completion cycle.
- `O_REG_ERR_ACK` ← `w_pdone`, sent to `apb2reg` to clear the error flag on the register-block side.
- `r_slv_err` is cleared at `w_pdone`; `O_PSLVERR` returns to 0 in the following cycle.

**Relationship with wait-states / ACK:**

- Counter mode: the error is reported in the `w_wait_done` cycle (when `O_PREADY` goes high, `w_pdone = 1`).
- ACK mode: the error is reported in the `I_REG_ACK` cycle (when `O_PREADY` goes high, `w_pdone = 1`); without an ACK, `O_PSLVERR` is held and the access hangs intentionally.

### 7.5 Output behavior summary

| Output | `p_use_ack = 0` | `p_use_ack = 1` |
|---|---|---|
| `O_PREADY` | Rises at `w_wait_done`, **held at 1** until next SETUP | Rises 1 cycle after `I_REG_ACK`, **held at 1** until next SETUP |
| `O_REG_ADDR` | Latched at `w_psel` | Latched at `w_psel` |
| `O_REG_WR_DATA` | Latched at `w_psel` when write, byte-filtered by `I_PSTRB`; not updated on reads | Same |
| `O_REG_WR` | 1-cycle pulse at `w_penable_pos & I_PWRITE` (writes only) | Level 1 from `w_penable_pos & I_PWRITE` until `w_pdone` (writes only) |
| `O_REG_RD` | 1-cycle pulse at `w_penable_pos & ~I_PWRITE` (reads only) | Level 1 from `w_penable_pos & ~I_PWRITE` until `w_pdone` (reads only) |
| `O_REG_ERR_ACK` | 1-cycle pulse at `w_pdone` | 1-cycle pulse at `w_pdone` |
| `O_PRDATA` | Latches `I_REG_RD_DATA` while `O_REG_RD = 1` (1 cycle) | Latches `I_REG_RD_DATA` while `O_REG_RD = 1` (every ACCESS cycle) |
| `O_PSLVERR` | `r_slv_err`, held until `w_pdone` | `r_slv_err`, held until `w_pdone` |

## 8. Reset and Initialization

`I_PRESET` (active low) resets all internal registers. The module is 
ready to accept a transfer immediately after reset deassertion.

| Register | Reset value | Notes |
|---|---|---|
| `wr_d` | `1'b0` | |
| `r_penable` | `1'b0` | |
| `wait_cnt` | `4'h0` | |
| `r_pready` | `1'b0` | |
| `r_ack_ready` | `1'b0` | |
| `r_slv_err` | `1'b0` | |
| `r_reg_addr` | `32'h0` | |
| `r_reg_wr_data` | `32'h0` | |
| `r_reg_rd_data` | `32'h0` | |

First transfer after reset follows the normal SETUP → ACCESS sequence.

## 9. Integration Guide

### 9.1 Connection to `apb2reg`

- `O_REG_*` → `I_REG_*` (1-to-1)
- `I_REG_ACK` ← `O_REG_ACK` (used only when `p_use_ack = 1`)
- `I_REG_ERR` ← `O_REG_ERR`

### 9.2 Choosing `p_use_ack`

| Scenario | Recommended | Reason |
|---|---|---|
| Register block contains CDC (e.g. `rw_reg`) | `p_use_ack = 1` | PREADY must wait for cross-domain completion |
| Register block is purely combinational | `p_use_ack = 0` | Lower latency, no handshake needed |

## 10. Verification Requirements

| ID | Test | Expected |
|---|---|---|
| TC01 | Single write (counter mode) | `O_REG_WR` pulses, `PREADY` rises correctly |
| TC02 | Single read (counter mode) | `O_REG_RD` pulses, `O_PRDATA` latched while `O_REG_RD` = 1 |
| TC03 | Single write (ACK mode) | `O_REG_WR` held until `w_pdone`, `PREADY` rises after ACK |
| TC04 | Single read (ACK mode) | `O_REG_RD` held until `w_pdone`, `O_PRDATA` tracks `I_REG_RD_DATA` throughout |
| TC05 | Back-to-back transfers | `PREADY` re-arms at next SETUP (`w_psel`) |
| TC06 | Byte strobe filter | Bytes with strobe = 0 keep old value; `4'h0` no change; `4'hF` full pass |
| TC07 | Error reporting (counter mode) | `I_REG_ERR` → `O_PSLVERR` held → cleared at `w_pdone` |
| TC08 | Error reporting (ACK mode) | `I_REG_ERR` → `O_PSLVERR` held until ACK arrives, then cleared at `w_pdone` |
| TC09 | Reset during transfer | All outputs return to reset values |
| TC10 | `p_wr_wait = 0` | No wait cycle inserted; `PREADY` in 1st ACCESS cycle |
| TC11 | `p_rd_wait = 1` | 1 wait cycle inserted; `wait_cnt` = 0, 1 then stops |
| TC12 | `O_REG_WR_DATA` on read | Value not updated (retains previous write data) |
| TC13 | `wait_cnt` in ACK mode | Counter stays at 0 throughout ACCESS |

## 11. Glossary

| Term | Meaning |
|---|---|
| APB | Advanced Peripheral Bus (ARM AMBA) |
| FSM | Finite State Machine |
| PREADY | APB Slave Ready signal |
| PSLVERR | APB Slave Error signal |
| CDC | Clock Domain Crossing |
| Pulse | Signal asserted for exactly one clock cycle |
| Held level | Signal asserted for multiple cycles until explicitly deasserted |
| Re-arm | Clear a held-level signal back to 0 so it can assert again on the next transfer |
```

---
