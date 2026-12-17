# Dual-Clock Register Slice

## 1. Overview

`rw_reg` is one register slice of width `DW`. The APB domain holds the 
shadow register (written when `PADDR == WADDR` and `WEN`), and the UART 
domain receives the value through a **strict 2-FF four-phase full handshake**: 
REQ (level) from the APB domain, ACK (level) from the UART domain, each 
crossing through a two-flop synchroniser. Every accepted write completes 
exactly one handshake cycle — no ACK is lost and no ACK is merged. `apb2reg` 
instantiates seven of these (EN, CSR, MODE, BRG, IE, IFCLR, TXD).

The module also emits a **single-cycle ACK pulse** (`O_ACK`) in the `O_CLK` 
domain whenever a new value has been captured into `O_UART_REG`. This ACK 
can be used by downstream logic (e.g. UART transmitter/receiver, sequencer, 
or an interrupt generator) to know that the APB write has propagated across 
the clock domain and the UART-side register now holds stable data.

## 2. Key Features

1. Strict 2-FF four-phase full handshake between APB and UART domains.
2. Data is sampled safely into the destination domain only after the REQ signal is fully settled.
3. Dual output registers: an APB shadow copy (`O_APB_REG`) and a synchronized UART-domain copy (`O_UART_REG`).
4. `O_ACK` 1-cycle pulse provided in the UART domain for precise capture timing.
5. Back-to-back writes are strictly serialized (a new write is blocked until the handshake fully returns to idle).
6. Support for asynchronous resets in both clock domains.

## 3. Block Diagram

![rw_reg Top-Level Block Diagram](../diagrams/export/FIG06_rw_reg_block_diagram.png)

*rw_reg block diagram. Two clock domains connected by a strict 2-FF four-phase 
handshake. REQ crosses into the UART domain through a 2-FF synchroniser; data 
is captured into `ro_uart_reg` when the synchronised REQ is detected (`wr_req_sync2 & ~wr_req_sync3`), and ACK is asserted 
back through another 2-FF synchroniser into the APB domain. The `O_ACK` pulse 
is generated one cycle after the capture by edge-detecting `wr_req_sync3`
(`wr_req_sync3 & ~wr_req_sync4`).*

## 4. Clock-Domain Synchronisation

### 4.1 Handshake signals

| Signal | Domain | Type | Description |
|---|---|---|---|
| `wr_req_apb` | I_CLK | reg | REQ level — asserted when a write is accepted; held until the ACK is observed. |
| `ro_apb_reg` | I_CLK | reg | Write data, kept **stable for the whole time REQ = 1**. |
| `wr_req_sync1/2` | O_CLK | reg | 2-FF synchroniser of REQ into the UART domain. |
| `wr_req_sync3` | O_CLK | reg | Delay of `wr_req_sync2` for the capture edge detection (`sync2 & ~sync3`). |
| `wr_req_sync4` | O_CLK | reg | Delay of `wr_req_sync3` for the `O_ACK` edge detection (`sync3 & ~sync4`). |
| `ro_uart_reg` | O_CLK | reg | Captures the data when `wr_req_sync2 & ~wr_req_sync3` is true (one `O_CLK` cycle after `wr_req_sync2` rises). |
| `wr_ack_uart` | O_CLK | reg | ACK level — asserted at the capture, held until REQ is seen low. |
| `wr_ack_sync1/2` | I_CLK | reg | 2-FF synchroniser of ACK back into the APB domain. |

### 4.2 Four-phase protocol

| Phase | Domain | Event |
|---|---|---|
| **1. REQ assert** | I_CLK | `WEN && PADDR == WADDR` accepted → `wr_req_apb = 1`, `ro_apb_reg ← PDATA`. |
| **2. Capture + ACK assert** | O_CLK | `wr_req_sync2 & ~wr_req_sync3` (2-FF settled + one cycle) → `ro_uart_reg` captures `ro_apb_reg` → `wr_ack_uart = 1`; the following cycle (`wr_req_sync3 & ~wr_req_sync4`) produces the one-cycle `O_ACK` pulse. |
| **3. ACK detect** | I_CLK | `wr_ack_sync2` rises (2-FF settled) → `wr_req_apb = 0`. |
| **4. REQ-low detect** | O_CLK | `wr_req_sync2` falls → `wr_ack_uart = 0`. Handshake idle, ready for the next write. |

**Strict serialisation:** a write is accepted only when the handshake is fully 
idle (`wr_req_apb = 0` **and** the ACK has returned low, `wr_ack_sync2 = 0`). 
A write arriving while the handshake is pending is **not accepted**. With 
`apb_slave` in ACK mode (`p_use_ack = 1`) this is guaranteed by the APB 
handshake itself — `O_PREADY` waits for the register-side ACK, so the next 
access cannot start before the handshake completes. In counter mode 
(`p_use_ack = 0`), back-to-back writes to the same register that arrive 
before the handshake completes are blocked.

### 4.3 Timing chart

![rw_reg handshake timing](../diagrams/export/FIG07_rw_reg_handshake.png)

**Figure 7:** `rw_reg` four-phase handshake timing (APB `I_CLK` → UART `O_CLK` through 2-FF synchronizers; `I_CLK` and `O_CLK` drawn with the same frequency and phase).


## 5. Parameters

| Parameter | Default | Description |
|---|---|---|
| DW | 32 | Register data width. `apb2reg` uses DW=32 for six slices and DW=9 for `UART_TXD`. |
| DAT_INI | {DW{1'b0}} | Reset value. `apb2reg` passes 32'h0000_0001 for `UART_EN`, 32'h0000_0146 for `UART_BRG`, 9'h000 for `UART_TXD`, and 0 for the other slices (see `apb2reg_spec.md`). |

## 6. Port List

### APB Domain

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| I_CLK | IN | — | APB | — | APB clock for the shadow register and the handshake REQ. |
| I_RST | IN | — | APB | LOW | APB reset, active low. Resets `ro_apb_reg`, `wr_req_apb` and the ACK synchroniser. |
| PADDR | IN | [29:0] | APB | — | Current APB word address, bits [31:2]. |
| WADDR | IN | [29:0] | APB | — | Word address of this register, bits [31:2]; write hits when PADDR == WADDR. |
| PDATA | IN | [DW-1:0] | APB | — | Write data, already masked by the per-register write mask. |
| WEN | IN | — | APB | — | Write enable from the APB slave. |

### UART Domain

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| O_CLK | IN | — | UART | — | UART clock for the REQ synchroniser, the data capture and the ACK generator. |
| O_RST | IN | — | UART | LOW | UART reset, active low. Resets the REQ synchroniser, the capture register and the ACK generator. |

### Outputs

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| O_APB_REG | OUT | [DW-1:0] | APB | — | APB shadow register, read back on the APB bus. |
| O_UART_REG | OUT | [DW-1:0] | UART | — | Register value captured in the UART domain; drives the REG_UART_* outputs. |
| O_ACK | OUT | — | UART | HIGH | Single-cycle pulse in the `O_CLK` domain, asserted in the cycle **after** the data capture — during this cycle `O_UART_REG` already holds the new value. |

## 7. Operation

### 7.1 APB write (I_CLK domain)

A write is accepted when `WEN && (PADDR == WADDR)` **and the handshake is 
idle** (`wr_req_apb == 0` and `wr_ack_sync2 == 0`):

- `ro_apb_reg` ← `PDATA` (registered on `I_CLK`, reset to `DAT_INI`).
- `wr_req_apb` ← 1 (phase 1).

`O_APB_REG` is driven directly from `ro_apb_reg` and is available for APB 
read-back in the same cycle as the next APB access. `ro_apb_reg` is not modified 
again until the handshake completes, so the data presented to the UART domain 
is stable.

When `wr_ack_sync2 == 1` (ACK observed through the 2-FF synchroniser, phase 3): 
`wr_req_apb` ← 0.

### 7.2 Four-phase transfer into the O_CLK domain

Two-flop synchroniser on REQ:

```text
wr_req_sync1 <= wr_req_apb;      // O_CLK
wr_req_sync2 <= wr_req_sync1;    // O_CLK
wr_req_sync3 <= wr_req_sync2;    // O_CLK
wr_req_sync4 <= wr_req_sync3;    // O_CLK (delay for O_ACK edge detect)
```

When `wr_req_sync2 & ~wr_req_sync3` is true (phase 2, one `O_CLK` cycle after `wr_req_sync2` rises):

```text
ro_uart_reg <= ro_apb_reg;       // capture (data stable during REQ)
wr_ack_uart <= 1'b1;             // ACK assert
```

`O_ACK` is a one-cycle pulse generated one cycle later (edge of `wr_req_sync3`):

```text
O_ACK = wr_req_sync3 & ~wr_req_sync4;    // O_CLK, 1-cycle pulse after capture
```

> `O_ACK` is high during the `O_CLK` cycle **after** the capture edge, so 
`O_UART_REG` is already stable on the `O_ACK` cycle. Downstream logic should 
sample `O_UART_REG` on the `O_ACK` cycle or later.

When `wr_req_sync2` falls (phase 4): `wr_ack_uart` ← 0. The ACK level crosses 
back through the two-flop synchroniser (`wr_ack_sync1/2`) into the APB domain 
to close the handshake.

### 7.3 Timing summary

| Event | Domain | Effect |
|---|---|---|
| `WEN && PADDR == WADDR` (handshake idle) | I_CLK | `ro_apb_reg` updates, `wr_req_apb = 1` (phase 1). |
| REQ crosses 2-FF sync | O_CLK | `wr_req_sync2` rises. |
| `wr_req_sync2 & ~wr_req_sync3` | O_CLK | `ro_uart_reg` captures, `wr_ack_uart = 1` (phase 2). |
| next O_CLK edge (`wr_req_sync3` rises) | O_CLK | `O_ACK` 1-cycle pulse (`wr_req_sync3 & ~wr_req_sync4`). |
| ACK crosses 2-FF sync | I_CLK | `wr_ack_sync2` rises, `wr_req_apb = 0` (phase 3). |
| REQ-low crosses 2-FF sync | O_CLK | `wr_req_sync2` falls, `wr_ack_uart = 0` (phase 4). |

## 8. Reset and Initialization

The module has independent asynchronous resets for each clock domain.

| Reset | Domain | Effect |
|---|---|---|
| `I_RST` (active low) | APB | Resets `ro_apb_reg` to `DAT_INI`; clears `wr_req_apb`, `wr_ack_sync1/2`. |
| `O_RST` (active low) | UART | Clears `wr_req_sync1/2/3/4`, `wr_ack_uart`; resets `ro_uart_reg` to `DAT_INI`; forces `O_ACK = 0`. |

After reset release, the first accepted APB write starts a fresh handshake 
(REQ 0→1 propagates to `O_CLK`, capture + ACK, REQ 1→0, ACK 1→0).

---
