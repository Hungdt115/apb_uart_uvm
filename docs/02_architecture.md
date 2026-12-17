# 2. Architecture

## Module hierarchy

| Module | Instances | Role |
|---|---|---|
| `uart_top` | 1 | Top level: APB integration, STA/IF assembly, interrupt output |
| `apb_slave` | 1 | APB4 protocol FSM (ACK mode, `p_use_ack = 1`) |
| `apb2reg` | 1 | Address decode + write masks + register CDC |
| `rw_reg` | 7 | Dual-clock register slices (EN, CSR, MODE, BRG, IE, IFCLR, TXD) |
| `uart_tx` | 1 | Transmitter: FSM, shifter, TX FIFO, baud generator |
| `uart_rx` | 1 | Receiver: FSM, oversampler, RX FIFO, baud generator |
| `uart_baud_gen` | 2 | Baud-rate generator (one per TX/RX) |
| `sync_fifo` | 2 | TX/RX FIFOs (depth 32, 9-bit words) |

## Port List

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
| S_PSTRB | IN | [3:0] | APB | — | APB byte strobes; used by `apb_slave` to byte-filter write data. |
| S_PPROT | IN | [2:0] | APB | — | APB protection; unused by the register logic. |
| S_PREADY | OUT | — | APB | — | APB ready. |
| S_PSLVERR | OUT | — | APB | — | APB slave error; asserted on an unmapped address (read or write), a read of the write-only `UART_TXD`, or a write to a read-only register. |
| S_PRDATA | OUT | [31:0] | APB | — | APB read data. |

### UART Serial Interface

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| UART_RXD | IN | — | UART | — | UART receive data line. |
| UART_TXD | OUT | — | UART | — | UART transmit data line. |
| UART_INT | OUT | — | UART | HIGH | Interrupt output — OR of the `UART_IF` flags. |

> Interrupts and error status are also exposed through the `UART_IE` / 
`UART_IF` / `UART_STA` registers (read via APB). `UART_INT` asserts when 
any `UART_IF` flag is set (not gated by `UART_IE`/`IRQ_EN` in the current 
RTL). No `UART_ERR` pin exists in the current RTL. A dedicated error 
output (frame error, timeout, ...) is planned for a future revision; it 
is shown in FIG01 for reference only.

> The `REG_UART_*` signals are internal connections between `uart_top` and 
`apb2reg` — not module ports (see [apb2reg spec](design/apb2reg_spec.md)).

## Clock domains

| Domain | Clock | Reset | Signals |
|---|---|---|---|
| APB | `PCLK` | `PRESETN` (active low) | APB bus, shadow registers |
| UART | `UART_CLK` | `RST_N` (active low, asynchronous) | Register values, TX/RX cores |

Clock-domain crossings:

- **Writes (APB → UART):** each write register is an `rw_reg` slice — APB shadow copy, 4-phase CDC handshake into the UART domain; the landing pulse (`REG_UART_BRG_WEN`, `REG_UART_TX_WEN`) is a one-cycle `UART_CLK` pulse.
- **Reads (UART → APB):** `UART_STA` / `UART_IF` are assembled combinationally by `uart_top` from the TX/RX status registers; `UART_RXD` is the RX FIFO combinational head (`O_PEEK`). All three are connected **directly** to the APB read mux (no 2-FF synchroniser), and the read data is registered in `apb_slave` (`O_PRDATA`). `uart_top` must keep these signals quasi-static (UART-event rate).
- **RX pop:** each APB read of `UART_RXD` issues a one-cycle `REG_UART_RX_REN` pulse in the UART domain (toggle → 2-FF sync → edge detect).
- **Baud ticks are clock enables**, never generated clocks — all logic runs on `UART_CLK`.

## Interrupt assembly

`uart_top` assembles `UART_IF` from the TX/RX status flags:

| IF bit | Flag | Source |
|---|---|---|
| 0 | TX_EMPTY | `TX_FIFO_EMPTY & TX_IDLE` |
| 1 | RX_READY | `~RX_FIFO_EMPTY` |
| 2 | TX_OVF | `uart_tx` (sticky) |
| 3 | RX_OVF | `uart_rx` (sticky) |
| 4 | RX_PARITY_ERR | `uart_rx` (sticky) |
| 5 | RX_FRAME_ERR | `uart_rx` (sticky) |
| 6 | TX_ALMOST_FULL | `uart_tx` |
| 7 | RX_ALMOST_FULL | `uart_rx` |
| 8 | TX_DONE | `uart_tx.O_TX_DONE` (level) |
| 9 | RX_DONE | `uart_rx.O_RX_DONE` (level) |

`UART_INT = |UART_IF` (current RTL does not gate it by `UART_IE` / `IRQ_EN`).
