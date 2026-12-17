# UART Receiver Core

## 1. Overview

`uart_rx` is the UART receiver core. It accepts the asynchronous serial line on `I_RXD`, reconstructs one UART frame, checks parity and stop bits, and pushes the completed word into an integrated `sync_fifo` that is read by the APB side through `UART_RXD`.

The receiver contains a 2-FF input synchroniser and start detector, a baud generator (`uart_baud_gen`), a six-state receiver FSM, data/stop counters, a frame-configuration latch, a shift register, an RX FIFO (`sync_fifo`), error/overflow flag logic, and status outputs.

Data width is selected at runtime through `I_UART_DBITS` (5/6/7/8/9 bits, default 8). Parity and stop bits come from `I_MODE[3:0]`; `I_MODE = 4'b0000` selects the default 8N1 frame. Parity and stop configuration is latched when a start bit is accepted.

The design is synchronous to `I_CLK`. Sampling strobes are one-cycle clock enables, never used as clocks.

The internal logic is organised into 8 functional blocks:

| # | Functional block | Responsibility |
|---|---|---|
| 1 | Baud enable / sampling control | Produce the 16x tick and mid-sample strobe |
| 2 | Input synchroniser & counters | 2-FF sync of `I_RXD`; phase/data/stop counters |
| 3 | RX FSM control | State transitions only |
| 4 | Flush / overflow / error flags | Flush edge detect; sticky overflow; parity/frame error flags |
| 5 | RX FIFO | `sync_fifo` instance and FIFO write/read strobes |
| 6 | Frame configuration latch | Capture parity enable/type and stop target at start edge |
| 7 | Receive shift register | Assemble data bits LSB-first; right-align for the FIFO |
| 8 | Status & data outputs | Receiver/FIFO status, `O_RX_DONE`, data head |

## 2. Key Features

1. 2-FF synchroniser on `I_RXD`; start detection on a sampled high→low transition of the synchronised line.
2. 16x oversampling with mid-bit sampling — the sample occurs on the 8th 16x tick after the baud restart.
3. Start-bit validation at its mid-point; a false start returns to IDLE without writing the FIFO.
4. Runtime data width 5/6/7/8/9 bits, LSB-first; word written to the FIFO right-aligned (`RX_DATA[N-1:0]`).
5. Runtime parity none/even/odd and stop length 1/2, latched when the start bit is accepted.
6. Parity error and framing error flags reflect the most recent evaluation; cleared by RX flush or reset.
7. Sticky overflow flag: set when a completed word cannot be stored in a full RX FIFO (word dropped).
8. Combinational RX FIFO head (`O_PEEK`) with pop on `I_RX_RD_EN`; exactly one FIFO write per frame.
9. Level-flag `O_RX_DONE` until the next start edge; `O_RX_IDLE` when the FIFO is empty and no frame is active.
10. Asynchronous active-low reset; `I_UART_EN` gates start detection and the baud generator.

## 3. Block Diagram

The `uart_rx` instance (`u_uart_rx`) sits inside `uart_top`; the module hierarchy and port list are in [02_architecture.md](../02_architecture.md), and the system block diagram is FIG01 in [01_introduction.md](../01_introduction.md).

![uart_rx block diagram](../diagrams/export/FIG13_uart_rx_block.png)

*uart_rx block diagram showing the 8 functional blocks, the `u_rx_fifo` and `u_rx_baud_gen` instances, the 2-FF input synchroniser on `I_RXD`, and the main interfaces (`I_RX_RD_EN`, `I_RX_FIFO_CLR`, `I_BRG_*`, `I_MODE`, `I_UART_DBITS`, `O_RX_*`).*

## 4. Parameters

| Parameter | Type | Default | Description |
|---|---|---:|---|
| `DATA_BITS` | Integer | 9 | Maximum supported data width; runtime width via `I_UART_DBITS`. |
| `RX_FIFO_DEPTH` | Integer | 32 | RX FIFO depth (power of two). |

The FIFO uses `ALMOST_FULL_TH = RX_FIFO_DEPTH - 2`. The baud generator uses `P_DIV_RST = 326` (9600 bps @ 50 MHz).

## 5. Port List

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| `I_CLK` | IN | 1 | — | — | UART clock. |
| `I_RST_N` | IN | 1 | `I_CLK` | LOW | Asynchronous active-low reset. |
| `I_UART_EN` | IN | 1 | `I_CLK` | HIGH | Receiver enable; gates start detection and the baud generator. |
| `I_BRG_DIV` | IN | 16 | `I_CLK` | — | Baud divisor. |
| `I_BRG_WR_EN` | IN | 1 | `I_CLK` | HIGH | Divisor write pulse. |
| `I_MODE` | IN | 4 | `I_CLK` | — | Frame format: `[0]` stop, `[1]` parity enable, `[2]` parity odd, `[3]` reserved. |
| `I_UART_DBITS` | IN | 3 | `I_CLK` | — | Data-width select (5/6/7/8/9). |
| `I_RXD` | IN | 1 | async | — | Serial receive input; synchronised internally. |
| `I_RX_RD_EN` | IN | 1 | `I_CLK` | HIGH | RX FIFO pop enable (one-cycle pulse per APB read of `UART_RXD`). |
| `I_RX_FIFO_CLR` | IN | 1 | `I_CLK` | HIGH | RX FIFO flush request (rising edge). |
| `O_RX_RD_DATA` | OUT | 9 | comb. | — | RX FIFO head (combinational); right-aligned `RX_DATA[N-1:0]`. |
| `O_RX_BUSY` | OUT | 1 | `I_CLK` | HIGH | Receiver active (state != IDLE). |
| `O_RX_DONE` | OUT | 1 | `I_CLK` | HIGH | Level flag: set at push, cleared at next start edge. |
| `O_RX_IDLE` | OUT | 1 | comb. | HIGH | FIFO empty and receiver not busy. |
| `O_RX_FIFO_FULL` | OUT | 1 | comb. | HIGH | RX FIFO full. |
| `O_RX_FIFO_EMPTY` | OUT | 1 | comb. | HIGH | RX FIFO empty. |
| `O_RX_FIFO_ALMOST_FULL` | OUT | 1 | comb. | HIGH | RX FIFO almost full. |
| `O_RX_FIFO_COUNT` | OUT | 6 | comb. | — | RX FIFO occupancy (0..32). |
| `O_RX_OVF` | OUT | 1 | `I_CLK` | HIGH | Sticky RX FIFO overflow. |
| `O_RX_PARITY_ERR` | OUT | 1 | `I_CLK` | HIGH | Parity error of the most recent parity sample. |
| `O_RX_FRAME_ERR` | OUT | 1 | `I_CLK` | HIGH | Framing error of the most recent stop-bit sample. |

All outputs are synchronous to `I_CLK` unless marked combinational.

## 6. Functional Blocks

**1. Baud enable / sampling control.** A `uart_baud_gen` instance produces the 16x tick. The enable is `I_UART_EN & busy`; the restart is the start edge. A phase counter counts the 16x ticks (0..15); the mid-sample strobe asserts on the 8th tick after restart. Sampling is therefore at the mid-point of each bit: `8 × BRG_DIV` UART clocks after the baud restart, repeated every `16 × BRG_DIV` clocks for subsequent bits.

**2. Input synchroniser and counters.** A 2-FF synchroniser brings `I_RXD` into the clock domain; a further delayed copy enables high→low edge detection on the synchronised line (start edge, only valid in IDLE when `I_UART_EN` is asserted). Counters: phase counter (16x phase), data-bit counter (counts accepted data samples), stop-bit counter (counts stop periods).

**3. RX FSM control.** The FSM manages state transitions only (table below). It does not assign counters, shift register, flags or FIFO strobes.

| Current state | Condition | Next state |
|---|---|---|
| IDLE | start edge | START |
| IDLE | otherwise | IDLE |
| START | mid-sample AND line = 0 (valid start) | DATA |
| START | mid-sample AND line = 1 (false start) | IDLE |
| START | otherwise | START |
| DATA | data-complete flag AND parity enabled (`I_MODE[1] = 1`) | PARITY |
| DATA | data-complete flag AND parity disabled (`I_MODE[1] = 0`) | STOP |
| DATA | otherwise | DATA |
| PARITY | mid-sample | STOP |
| PARITY | otherwise | PARITY |
| STOP | stop-complete flag | PUSH |
| STOP | otherwise | STOP |
| PUSH | unconditional (1 cycle) | IDLE |

*Debug notes:*
- The data-complete flag requires `state == DATA` and compares the 0-based data-bit counter against `N-1` (`w_dbits - 1`).
- The `DATA → PARITY` transition checks the parity enable latched at the start edge (`r_parity_en`); the RX FSM does not re-sample `I_MODE` mid-frame.
- The stop-complete flag compares the stop counter against the latched stop target (1 or 2).
- The PUSH state lasts exactly one cycle: FIFO write happens here.

**4. Flush / overflow / error flags.** A rising edge on `I_RX_FIFO_CLR` produces a one-cycle flush pulse that empties the FIFO, clears the sticky overflow flag and both error flags, and returns the FSM to IDLE; an active frame is aborted. The overflow flag sets when a completed word is dropped because the FIFO is full. Parity-error and frame-error flags are re-evaluated at each parity/stop sample and reflect the most recent evaluation.

**5. RX FIFO.** A `sync_fifo` instance buffers received words. Its write enable is asserted only in PUSH state (one FIFO write per frame). Its read enable is driven by `I_RX_RD_EN` (pop on APB read of `UART_RXD`). The module exposes the FIFO's combinational head so the APB read returns the word being popped in the same access. Full, empty, almost-full and occupancy outputs drive the corresponding status outputs.

**6. Frame configuration latch.** At the start edge the receiver latches the parity enable (`I_MODE[1]`), parity type (`I_MODE[2]`) and stop target (`I_MODE[0] ? 2 : 1`). These values remain stable for the rest of the frame regardless of `I_MODE` changes. Data width is **not** latched — `I_UART_DBITS` is decoded continuously and must remain stable during the frame.

**7. Receive shift register.** Each data mid-sample shifts the synchronised line into the shift register (LSB-first, entering at the MSB). After N samples the N-bit word occupies the N MSBs; a right-aligning path shifts it down so the received word appears at `O_RX_RD_DATA[N-1:0]` with bits above N reading 0.

**8. Status and data outputs.** `O_RX_BUSY` covers START through PUSH states. `O_RX_DONE` is a level flag set at PUSH and cleared at the next start edge. `O_RX_IDLE` is high when the FIFO is empty and the receiver is not busy (it does **not** mean "waiting for a start bit"). `O_RX_OVF` is sticky; `O_RX_PARITY_ERR` and `O_RX_FRAME_ERR` are re-evaluated flags. FIFO flags mirror the FIFO status.

## 7. Frame Format

A frame consists of one low start bit (validated at its mid-point), N data bits (LSB first), an optional parity bit, and 1 or 2 high stop bits.

| `I_MODE[3:0]` | Format | Stop | Parity | `[2]` ODD |
|---|---|---|---|---|
| `4'b0000` | 8N1 (default) | 1 | none | — |
| `4'b0010` | 8E1 | 1 | even | 0 |
| `4'b0110` | 8O1 | 1 | odd | 1 |
| `4'b0001` | 8N2 | 2 | none | — |
| `4'b0011` | 8E2 | 2 | even | 0 |
| `4'b0111` | 8O2 | 2 | odd | 1 |

`I_MODE[3]` is reserved and must be 0.

| `I_UART_DBITS[2:0]` | Data bits |
|---|---|
| `3'b000` | 8 (default) |
| `3'b001` | 5 |
| `3'b010` | 6 |
| `3'b011` | 7 |
| `3'b100` | 9 |
| `3'b101..111` | Reserved → treated as 8 |

Parity and stop are latched at the start edge. Data width is decoded continuously and must remain stable during the frame. `I_UART_EN` must remain asserted for the whole frame.

## 8. Reset and Initialization

`I_RST_N` (asynchronous, active low) leaves the receiver idle and ready for a frame when `I_UART_EN = 1`. FSM state = IDLE, phase/data counters cleared, stop counter = 1, shift register = 0, synchroniser registers = 1 (idle-high), parity/stop configuration cleared to none/1-stop, all flags cleared, FIFO empty. The baud generator resets its divisor to 326.

## 9. Operation Summary

1. In IDLE, a high→low transition of the synchronised line produces the start edge; baud phase restarts, counters reset, configuration latched.
2. START validates the line at the start-bit mid-point. If still low → DATA; if high → back to IDLE (false start).
3. DATA samples each data bit at its mid-point; after N samples the data-complete flag asserts.
4. Optional PARITY samples the parity bit and updates the parity-error flag.
5. STOP samples 1 or 2 stop bits and updates the framing-error flag.
6. PUSH writes the right-aligned word to the RX FIFO (one cycle) and sets `O_RX_DONE`.
7. The FSM returns to IDLE. The word is available at the FIFO head for APB read; reading pops it.
8. RX flush (rising edge on `I_RX_FIFO_CLR`) resets the FSM to IDLE, empties the FIFO, clears error/overflow flags, and aborts an active frame.

`I_UART_EN` must not be changed during a frame: deasserting it mid-frame stops the 16x ticks and freezes the FSM; re-enabling restarts the baud phase and corrupts frame timing.

## 10. Related Specifications

| Specification | Relationship |
|---|---|
| `sync_fifo_spec.md` | RX FIFO read timing, flush, flags, simultaneous R/W |
| `uart_baud_gen_spec.md` | 16x tick generation, divisor update, enable/restart |
| `apb2reg_spec.md` | `UART_RXD` read/pop mapping, `UART_STA` RX fields, `CSR[1]` flush |
| `uart_tx_spec.md` | Transmit side of the same frame format / loopback partner |
| [`../02_architecture.md`](../02_architecture.md) | System block diagram (position of `uart_rx`) |
| [`../03_register_map.md`](../03_register_map.md) | `UART_RXD`, `UART_STA` RX fields, `UART_IF` RX flags |