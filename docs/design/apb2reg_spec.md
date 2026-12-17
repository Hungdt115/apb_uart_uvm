# APB-to-Register Address Decoder (`apb2reg`)

## 1. Overview & Architecture

`apb2reg` decodes 32-bit APB word addresses across 10 UART registers, applies 
per-register write masks, and flags unmapped accesses or writes to read-only 
registers via `O_REG_ERR` (reported by `apb_slave` on `PSLVERR`).

The module implements three distinct data paths, each with a different CDC 
strategy:

**Read/Write registers** (`UART_EN`, `UART_CSR`, `UART_MODE`, `UART_BRG`, 
`UART_IE`, `UART_IFCLR`, `UART_TXD`) are `rw_reg` slices. Each write crosses 
from `PCLK` to `UART_CLK` through a strict four-phase handshake; the value is 
stable in both domains once the handshake completes.

**Read-only registers** (`UART_STA`, `UART_IF`) and the RX FIFO head 
(`UART_RXD`) are status outputs driven by `uart_top` (live status flags and the
FIFO combinational head) connected directly to the APB read mux — no 2-FF
synchroniser. Reads are answered in the same cycle as 
the request. This is safe because `uart_top` drives these signals from 
registers that change only at UART-event rate (far below `PCLK`), making them 
quasi-static from the APB domain's perspective. Reading `UART_RXD` additionally 
issues a one-cycle pop pulse (`REG_UART_RX_REN`) in the UART domain, generated 
by a toggle synchroniser (toggle → 2-FF → edge detect).

**Write acknowledgement** is aggregated across all seven `rw_reg` slices. 
Each slice emits a one-cycle ACK in the UART domain when its handshake 
completes. `apb2reg` combines these ACKs with a single toggle synchroniser 
(OR → toggle → 2-FF → edge detect), producing a one-cycle PCLK pulse that 
is ORed with the read strobe to form `O_REG_ACK`. This uses only three 
flip-flops regardless of how many registers exist, and safely transfers 
single-cycle events across the clock boundary without loss.

## 2. Port List

### Clocks, Resets & APB Register Interface

| Signal | Dir | Width | Clock | Active | Description |
| --- | --- | --- | --- | --- | --- |
| `PCLK` | IN | — | APB | — | APB clock. |
| `PRESETN` | IN | — | APB | LOW | Active-low APB asynchronous reset. |
| `UART_CLK` | IN | — | UART | — | UART clock. |
| `RST_N` | IN | — | UART | LOW | Active-low UART asynchronous reset. |
| `I_REG_ADDR` | IN | [31:0] | APB | — | Word address from APB access phase. |
| `I_REG_WR` | IN | — | APB | — | Register write strobe. |
| `I_REG_RD` | IN | — | APB | — | Register read strobe. |
| `I_REG_WR_DATA` | IN | [31:0] | APB | — | Masked write data. |
| `I_REG_ERR_ACK` | IN | — | APB | — | Clears `O_REG_ERR` on access completion. |
| `O_REG_RD_DATA` | OUT | [31:0] | APB | — | Selected register read data. |
| `O_REG_ACK` | OUT | — | APB | — | Same-cycle on `I_REG_RD`; `w_wr_ack_pclk` pulse on writes. |
| `O_REG_ERR` | OUT | — | APB | — | Unmapped address or write to read-only register. |

### UART Interface (`uart_top`)

| Signal | Dir | Width | Clock | Active | Description |
| --- | --- | --- | --- | --- | --- |
| `REG_UART_EN` | OUT | — | UART | — | UART enable (`UART_EN[0]`). |
| `REG_UART_CSR` | OUT | [31:0] | UART | — | CSR value; bits `0`, `1`, `5` are 1-cycle pulses. |
| `REG_UART_MODE` | OUT | [31:0] | UART | — | Mode configuration (`0` = 8N1). |
| `REG_UART_BRG` | OUT | [15:0] | UART | — | Baud divisor (`BRG_DIV`). |
| `REG_UART_BRG_WEN` | OUT | — | UART | HIGH | 1-cycle pulse when `REG_UART_BRG` lands in `UART_CLK`. |
| `REG_UART_DBITS` | OUT | [2:0] | UART | — | Data-bits select from `UART_CSR[10:8]`. |
| `REG_UART_IE` | OUT | [31:0] | UART | — | Interrupt enable mask. |
| `REG_UART_IFCLR` | OUT | [31:0] | UART | — | Interrupt flag clear register. |
| `REG_UART_TXD` | OUT | [8:0] | UART | — | TX data word landed in `UART_CLK`. |
| `REG_UART_TX_WEN` | OUT | — | UART | HIGH | 1-cycle push strobe into TX FIFO. |
| `REG_UART_RX_REN` | OUT | — | UART | HIGH | 1-cycle pop strobe from RX FIFO per `UART_RXD` read. |
| `REG_UART_RXD` | IN | [8:0] | UART | — | RX FIFO head (direct to read mux). |
| `REG_UART_STA` | IN | [31:0] | UART | — | Status register from `uart_top` (direct to read mux). |
| `REG_UART_IF` | IN | [31:0] | UART | — | Interrupt flags from `uart_top` (direct to read mux). |

## 3. Register Map & Reset Values

### Summary

| Name | Offset | Access | Reset | Write Mask |
|---|---|---|---|---|
| `UART_EN` | `0x00` | rw | `32'h0000_0001` | `32'h0000_0001` |
| `UART_CSR` | `0x04` | rw | `32'h0000_0000` | `32'h0000_07FF` |
| `UART_STA` | `0x08` | ro | `32'h0000_0000` | `32'h0000_0000` |
| `UART_MODE` | `0x0C` | rw | `32'h0000_0000` | `32'h0000_000F` |
| `UART_BRG` | `0x10` | rw | `32'h0000_0146` | `32'h0000_FFFF` |
| `UART_IE` | `0x14` | rw | `32'h0000_0000` | `32'h0000_03FF` |
| `UART_IF` | `0x18` | ro | `32'h0000_0000` | `32'h0000_0000` |
| `UART_IFCLR` | `0x1C` | rw | `32'h0000_0000` | `32'h0000_00FF` |
| `UART_TXD` | `0x100` | wo | `32'h0000_0000` | `32'h0000_01FF` |
| `UART_RXD` | `0x200` | ro | `32'h0000_0000` | `32'h0000_0000` |

---

### UART_EN (0x00)

UART enable register. Reset = enabled (normal operation right after reset).

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 0 | EN | rw | 0x1 | UART enable. `0` = disable, `1` = enable. Also exposed on `REG_UART_EN`. |
| 31:1 | — | ro | 0x0 | Reserved (reads as 0). |

---

### UART_CSR (0x04)

Control & Status register. Bits `0`, `1`, `5` are **w1s** (write-1-to-set) 
self-clearing pulses; other bits are `rw` levels.

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 0 | TX_FIFO_CLR | w1s | 0x0 | TX FIFO flush. Write 1 → 1-cycle `UART_CLK` pulse (ANDed with landing ACK). Reads back as 0. |
| 1 | RX_FIFO_CLR | w1s | 0x0 | RX FIFO flush. Write 1 → 1-cycle `UART_CLK` pulse. Reads back as 0. |
| 2 | TX_EN | rw | 0x0 | Enable transmitter. |
| 3 | RX_EN | rw | 0x0 | Enable receiver start-bit detection. |
| 4 | LOOPBACK_EN | rw | 0x0 | Internal loopback. Toggling this bit automatically triggers an RX FIFO flush and resets the receiver to `S_IDLE`. |
| 5 | ERR_CLR | w1s | 0x0 | Clear sticky error flags (PARITY_ERR, FRAME_ERR, OVF). Reads back as 0. |
| 6 | IRQ_EN | rw | 0x0 | Global interrupt enable. |
| 7 | AUTO_FLOW_EN | rw | 0x0 | Auto flow control enable. |
| 10:8 | DBITS | rw | 0x0 | Data-bits select (see encoding below). |
| 31:11 | — | ro | 0x0 | Reserved (reads as 0). |

**DBITS encoding:**

| DBITS[2:0] | Data bits |
|---|---|
| 3'b000 | 8 (default) |
| 3'b001 | 5 |
| 3'b010 | 6 |
| 3'b011 | 7 |
| 3'b100 | 9 |
| 3'b101..111 | Reserved → treated as 8 |

---

### UART_STA (0x08, read-only)

Status register. Driven directly from `uart_top` (registered, quasi-static). 
Write raises `O_REG_ERR`.

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 0 | TX_BUSY | ro | 0x0 | TX shifter active. |
| 1 | TX_IDLE | ro | 0x0 | TX FIFO empty and shifter idle. |
| 2 | TX_OVF | ro | 0x0 | TX FIFO overflow (sticky). |
| 8:3 | TX_FIFO_COUNT | ro | 0x0 | TX FIFO occupancy (0..32). |
| 9 | TX_FIFO_FULL | ro | 0x0 | TX FIFO full. |
| 10 | TX_FIFO_EMPTY | ro | 0x0 | TX FIFO empty. |
| 11 | TX_FIFO_ALMOST_FULL | ro | 0x0 | TX FIFO almost-full. |
| 15:12 | — | ro | 0x0 | Reserved. |
| 16 | RX_BUSY | ro | 0x0 | RX receiver active. |
| 17 | RX_IDLE | ro | 0x0 | RX idle (waiting for start bit). |
| 18 | RX_OVF | ro | 0x0 | RX FIFO overflow (sticky). |
| 19 | RX_PARITY_ERR | ro | 0x0 | RX parity error (sticky). |
| 20 | RX_FRAME_ERR | ro | 0x0 | RX framing error (sticky). |
| 26:21 | RX_FIFO_COUNT | ro | 0x0 | RX FIFO occupancy (0..32). |
| 27 | RX_FIFO_FULL | ro | 0x0 | RX FIFO full. |
| 28 | RX_FIFO_EMPTY | ro | 0x0 | RX FIFO empty. |
| 29 | RX_FIFO_ALMOST_FULL | ro | 0x0 | RX FIFO almost-full. |
| 31:30 | — | ro | 0x0 | Reserved. |

---

### UART_MODE (0x0C)

UART frame format configuration.

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 0 | STOP_BITS | rw | 0x0 | `0` = 1 stop bit, `1` = 2 stop bits. |
| 1 | PARITY_EN | rw | 0x0 | `0` = no parity, `1` = parity enabled. |
| 2 | PARITY_ODD | rw | 0x0 | `0` = even, `1` = odd (only when PARITY_EN = 1). |
| 3 | — | rw | 0x0 | Reserved (0). |
| 31:4 | — | ro | 0x0 | Reserved. |

`MODE = 0` → 8N1.

---

### UART_BRG (0x10)

Baud-rate generator divisor.

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 15:0 | BRG_DIV | rw | 0x0146 | 16-bit divisor. Reset = 326 → 9600 bps @ 50 MHz. Exposed on `REG_UART_BRG[15:0]`; `REG_UART_BRG_WEN` pulses when the value lands in the UART domain. |
| 31:16 | — | ro | 0x0 | Reserved. |

---

### UART_IE (0x14)

Interrupt Enable register. Individual enables gate the corresponding flags in 
`UART_IF`. Global mask is `UART_CSR[6]` (IRQ_EN).

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 0 | TX_EMPTY_IE | rw | 0x0 | Enable on TX empty & idle. |
| 1 | RX_READY_IE | rw | 0x0 | Enable on RX data available. |
| 2 | TX_OVF_IE | rw | 0x0 | Enable on TX FIFO overflow. |
| 3 | RX_OVF_IE | rw | 0x0 | Enable on RX FIFO overflow. |
| 4 | RX_PARITY_ERR_IE | rw | 0x0 | Enable on RX parity error. |
| 5 | RX_FRAME_ERR_IE | rw | 0x0 | Enable on RX framing error. |
| 6 | TX_ALMOST_FULL_IE | rw | 0x0 | Enable on TX FIFO almost full. |
| 7 | RX_ALMOST_FULL_IE | rw | 0x0 | Enable on RX FIFO almost full. |
| 8 | TX_DONE_IE | rw | 0x0 | Enable on frame transmission done. |
| 9 | RX_DONE_IE | rw | 0x0 | Enable on frame reception done. |
| 31:10 | — | ro | 0x0 | Reserved. |

---

### UART_IF (0x18, read-only)

Interrupt Flag register. Driven directly from `uart_top` (live status flags, 
quasi-static). Flags are cleared via `UART_IFCLR`, not by writing this register. 
Write raises `O_REG_ERR`.

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 0 | TX_EMPTY_IF | ro | 0x0 | TX empty & idle flag. |
| 1 | RX_READY_IF | ro | 0x0 | RX data ready flag. |
| 2 | TX_OVF_IF | ro | 0x0 | TX FIFO overflow flag. |
| 3 | RX_OVF_IF | ro | 0x0 | RX FIFO overflow flag. |
| 4 | RX_PARITY_ERR_IF | ro | 0x0 | RX parity error flag. |
| 5 | RX_FRAME_ERR_IF | ro | 0x0 | RX framing error flag. |
| 6 | TX_ALMOST_FULL_IF | ro | 0x0 | TX FIFO almost full flag. |
| 7 | RX_ALMOST_FULL_IF | ro | 0x0 | RX FIFO almost full flag. |
| 8 | TX_DONE_IF | ro | 0x0 | Frame transmission done (level). |
| 9 | RX_DONE_IF | ro | 0x0 | Frame reception done (level). |
| 31:10 | — | ro | 0x0 | Reserved. |

---

### UART_IFCLR (0x1C)

Interrupt Flag Clear register. Write-1-to-clear (`W1C`).

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 7:0 | IFCLR | rw | 0x0 | Writing 1 clears the corresponding `UART_IF[7:0]` flag. |
| 31:8 | — | ro | 0x0 | Reserved. |

> **Note:** Bits `8` and `9` of `UART_IF` (TX_DONE, RX_DONE) are not clearable 
> via `UART_IFCLR`; they deassert at the next frame.

---

### UART_TXD (0x100, write-only)

TX data. Writing pushes a 9-bit word through `rw_reg` CDC; `REG_UART_TX_WEN` 
pulses when the word lands, pushing it into the TX FIFO. Read raises 
`O_REG_ERR`.

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 8:0 | TX_DATA | wo | 0x0 | Transmit data word (width selected by `UART_CSR[10:8]`). |
| 31:9 | — | wo | 0x0 | Reserved (writes masked out). |

---

### UART_RXD (0x200, read-only)

RX data. Returns the RX FIFO head (`O_PEEK` from `uart_rx`, combinational,
direct to read mux). Each read pulses `REG_UART_RX_REN` (1-cycle `UART_CLK`) to pop the 
FIFO. Write raises `O_REG_ERR`.

| Bits | Field | Access | Reset | Description |
|---|---|---|---|---|
| 8:0 | RX_DATA | ro | 0x0 | RX FIFO head. |
| 31:9 | — | ro | 0x0 | Reserved (reads as 0). |

> **Note:** Back-to-back reads within the pop latency (a few `UART_CLK` cycles)
> may return the same word: the FIFO read pointer advances once the pop pulse
> has crossed into the UART domain.

## 4. CDC, Timing & Reset Notes

* **RW writes**: Governed by `rw_reg` four-phase handshake (`rw_reg_spec.md`); `apb_slave` uses `p_use_ack = 1`.
* **RO / RXD reads**: Combinational read mux from `uart_top` status outputs (`UART_STA`/`UART_IF` live flags, `UART_RXD` FIFO combinational head); `O_REG_ACK` asserts in the same `PCLK` cycle as `I_REG_RD`. No 2-FF sync on `REG_UART_STA/IF/RXD` (quasi-static assumption; restore 2-FF sync if strict CDC check is required).
* **CDC logic registers**: `r_rx_rd_toggle` and `r_ack_sync1/2` reset to `1'b0` under `PRESETN` / `RST_N`. After reset release, registers hold their reset values and accept accesses immediately.

