# APB4 UART Controller — Overall Specification

## 1. Overview

APB UART is a UART controller accessed over an APB4 slave interface. The top module `uart_top` pairs an APB protocol FSM (`apb_slave`) with an address decoder (`apb2reg`) that exposes ten memory-mapped registers (UART_EN, UART_CSR, UART_STA, UART_MODE, UART_BRG, UART_IE, UART_IF, UART_IFCLR, UART_TXD, UART_RXD). Write registers are `rw_reg` dual-clock slices; STA/IF/RXD are registered `uart_top` outputs connected directly to the APB read mux.

This page is the specification of the top module. Every submodule has its own spec page, linked from the [Submodule Instances](#4-submodule-instances) table.

## 2. Features

- APB4 Slave Interface — two-phase setup/access handshake
- ACK-based PREADY — ready follows the register acknowledge (p_use_ack = 1); wait-state counter mode (p_wr_wait/p_rd_wait) available but disabled
- Dual Clock Domains — APB ↔ UART with two-FF synchroniser per write register; status/interrupt/RX-data values connect directly to the read mux (no 2-FF)
- 10 Memory-Mapped Registers — UART_EN, UART_CSR, UART_STA, UART_MODE, UART_BRG, UART_IE, UART_IF, UART_IFCLR, UART_TXD, UART_RXD
- Programmable Data Width — 5/6/7/8/9 bits per frame via UART_CSR[10:8] (DBITS)
- Write Masking — per-register masks protect reserved bits
- Slave Error Reporting — PSLVERR on unmapped address access
- Interrupt Support — Interrupt Enable (IE), Flag (IF), Clear (IFCLR) registers + `UART_INT` output (OR of the `UART_IF` flags)
- Baud Rate Generator — 16-bit divisor register (UART_BRG[15:0])


## 3. Block Diagram

![Block Diagram](docs/diagrams/apb_uart_diagram.png)

## 4. Submodule Instances

| Instance | Module | Spec | Description |
|---|---|---|---|
| u_apb_slave | apb_slave | [open](docs/hw/apb_uart/spec/apb_slave_spec.md) | Configured with p_use_ack=1'h1, p_wr_wait=4'h0, p_rd_wait=4'h1. |
| u_apb2reg | apb2reg | [open](docs/hw/apb_uart/spec/apb2reg_spec.md) | Instantiates seven rw_reg slices (EN, CSR, MODE, BRG, IE, IFCLR, TXD); STA/IF/RXD are assembled inside uart_top — UART_IF aggregates the TX/RX interrupt flags (incl. TX_DONE[8], RX_DONE[9]). |

## 5. Port List

### Clocks & Resets

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| PCLK | IN | — | APB | — | APB clock. |
| PRESETN | IN | — | APB | LOW | APB reset, active low. |
| UART_CLK | IN | — | UART | — | UART clock. |
| RST_N | IN | — | UART | LOW | UART reset, active low. |

### APB4 Slave Interface

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| S_PWRITE | IN | — | APB | — | APB write (1) / read (0). |
| S_PSEL | IN | — | APB | — | APB module select. |
| S_PENABLE | IN | — | APB | — | APB enable (access phase). |
| S_PADDR | IN | [31:0] | APB | — | APB address. |
| S_PWDATA | IN | [31:0] | APB | — | APB write data. |
| S_PSTRB | IN | [3:0] | APB | — | APB byte strobes; unused by the register logic. |
| S_PPROT | IN | [2:0] | APB | — | APB protection; unused by the register logic. |
| S_PREADY | OUT | — | APB | — | APB ready. |
| S_PSLVERR | OUT | — | APB | — | APB slave error; asserted when the accessed address hits no register. |
| S_PRDATA | OUT | [31:0] | APB | — | APB read data. |

### UART Serial Interface

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| UART_RXD | IN | — | UART | — | UART receive data line (from external device). |
| UART_TXD | OUT | — | UART | — | UART transmit data line (from uart_tx). |
| UART_INT | OUT | — | UART | HIGH | Interrupt output — OR of the `UART_IF` flags. |

> Interrupts and error status are also exposed through the `UART_IE` / `UART_IF` / `UART_STA` registers (read via APB). `UART_INT` asserts when any `UART_IF` flag is set (not gated by `UART_IE`/`IRQ_EN` in the current RTL). No `UART_ERR` pin exists.

> The `REG_UART_*` signals (EN, CSR, STA, MODE, BRG, DBITS, IE, IF, IFCLR, TXD, TX_WEN, RXD, RX_REN) are internal connections between `uart_top` and its `apb2reg` instance — not module ports. Their definitions live in the [apb2reg spec](docs/hw/apb_uart/spec/apb2reg_spec.md).

## 6. Register Map

> **Register details** (bit fields, write masks, encodings) live on the [apb2reg spec page](docs/hw/apb_uart/spec/apb2reg_spec.md).

| Register | Offset | Access | Reset | Description |
|---|---|---|---|---|
| [UART_EN](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-en) | 0x00 | rw | 0x0000_0001 | UART enable register (enabled by default). |
| [UART_CSR](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-csr) | 0x04 | rw | 0x0000_0000 | Control & Status register (incl. DBITS[10:8]). |
| [UART_STA](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-sta-read-only) | 0x08 | ro | 0x0000_0000 | Status register — level status signals. |
| [UART_MODE](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-mode) | 0x0C | rw | 0x0000_0000 | UART mode configuration. |
| [UART_BRG](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-brg) | 0x10 | rw | 0x0000_0146 | Baud rate generator divisor (326 = 9600 bps @ 50 MHz). |
| [UART_IE](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-ie) | 0x14 | rw | 0x0000_0000 | Interrupt Enable register. |
| [UART_IF](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-if-read-only) | 0x18 | ro | 0x0000_0000 | Interrupt Flag register (level flags). |
| [UART_IFCLR](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-ifclr) | 0x1C | rw | 0x0000_0000 | Interrupt Flag Clear register. |
| [UART_TXD](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-txd-write-only) | 0x100 | wo | 0x0000_0000 | TX data — write pushes a 9-bit data word into the TX FIFO. |
| [UART_RXD](docs/hw/apb_uart/spec/apb2reg_spec.md#uart-rxd-read-only) | 0x200 | ro | 0x0000_0000 | RX data — read pops the RX FIFO head. |
