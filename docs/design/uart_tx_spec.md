# UART Transmitter Core

## 1. Overview

`uart_tx` is the UART transmitter core. The APB side pushes words through `REG_UART_TXD` / `REG_UART_TX_WEN`; the transmitter serialises the buffered words on `O_TXD`, LSB first.

The transmitter contains a TX FIFO (`sync_fifo`), a baud generator (`uart_baud_gen`), a FIFO pop controller, data/stop counters, a state-transition FSM, frame-configuration logic latched at frame load, TXD generation, and status outputs.

Data width is selected at runtime through `I_UART_DBITS` (5/6/7/8/9 bits, default 8). Parity and stop bits come from `I_MODE[3:0]`; `I_MODE = 4'b0000` selects the default 8N1 frame.

The design is synchronous to `I_CLK`. The bit tick is a one-cycle clock enable, never used as a clock.

The internal logic is organised into 8 functional blocks:

| # | Functional block | Responsibility |
|---|---|---|
| 1 | Baud enable generation | Produce the one-cycle bit tick |
| 2 | Bit / stop counters | Count data bits and stop periods; produce completion flags |
| 3 | FSM control | State transitions only |
| 4 | FIFO write / flush / overflow | FIFO write, flush edge detect, sticky overflow |
| 5 | Data buffer pop | Pop → hold → start controller and frame-load event |
| 6 | Frame configuration | Latch parity and stop target at frame load |
| 7 | Transmit data generation | Shift register and TXD mux |
| 8 | Status flags | Transmitter and FIFO status outputs |

## 2. Key Features

1. TX FIFO (`sync_fifo`, depth 32, 9-bit words) decouples APB writes from the serialiser; writes accepted even while `I_UART_EN = 0`.
2. Pop → hold → start controller: exactly one FIFO pop per frame.
3. Runtime data width 5/6/7/8/9 bits, LSB first.
4. Frame = 1 start bit + N data bits + optional parity + 1/2 stop bits. Default 8N1.
5. Parity none/even/odd and stop length latched at frame load.
6. Bit and stop counters with explicit terminal conditions.
7. Flush clears FIFO and sticky overflow, cancels a pending pop/start; an in-flight frame is not aborted.
8. Sticky `TX_OVF` overflow flag.
9. Level-flag `O_TX_DONE` at stop completion; `O_TX_IDLE` when FIFO empty and not busy.
10. Asynchronous active-low reset.

## 3. Block Diagram

The `uart_tx` instance (`u_uart_tx`) sits inside `uart_top`; the module hierarchy and port list are in [02_architecture.md](../02_architecture.md), and the system block diagram is FIG01 in [01_introduction.md](../01_introduction.md).

![uart_tx block diagram](../diagrams/export/FIG11_uart_tx_block.png)

*uart_tx block diagram showing the 8 functional blocks, the `u_tx_fifo` and `u_tx_baud_gen` instances, and the main interfaces (`I_TX_WR_*`, `I_BRG_*`, `I_MODE`, `I_UART_DBITS`, `O_TXD`, `O_TX_*`, `O_TX_FIFO_*`).*

## 4. Parameters

| Parameter | Type | Default | Description |
|---|---|---:|---|
| `DATA_BITS` | Integer | 9 | Maximum supported data width; runtime width via `I_UART_DBITS`. |
| `TX_FIFO_DEPTH` | Integer | 32 | TX FIFO depth (power of two). |

The FIFO uses `ALMOST_FULL_TH = TX_FIFO_DEPTH - 2`. The baud generator uses `P_DIV_RST = 326` (9600 bps @ 50 MHz).

## 5. Port List

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| `I_CLK` | IN | 1 | — | — | UART clock. |
| `I_RST_N` | IN | 1 | `I_CLK` | LOW | Asynchronous active-low reset. |
| `I_UART_EN` | IN | 1 | `I_CLK` | HIGH | Transmitter enable. |
| `I_BRG_DIV` | IN | 16 | `I_CLK` | — | Baud divisor. |
| `I_BRG_WR_EN` | IN | 1 | `I_CLK` | HIGH | Divisor write pulse. |
| `I_MODE` | IN | 4 | `I_CLK` | — | Frame format: `[0]` stop, `[1]` parity enable, `[2]` parity odd, `[3]` reserved. |
| `I_UART_DBITS` | IN | 3 | `I_CLK` | — | Data-width select (5/6/7/8/9). |
| `I_TX_WR_EN` | IN | 1 | `I_CLK` | HIGH | TX FIFO write enable (not gated by `I_UART_EN`). |
| `I_TX_WR_DATA` | IN | 9 | `I_CLK` | — | TX FIFO write word. |
| `I_TX_FIFO_CLR` | IN | 1 | `I_CLK` | HIGH | TX FIFO flush request (rising edge). |
| `O_TXD` | OUT | 1 | comb. | — | Serial transmit output (idle high). |
| `O_TX_BUSY` | OUT | 1 | `I_CLK` | HIGH | Transmitter active. |
| `O_TX_DONE` | OUT | 1 | `I_CLK` | HIGH | Level flag: stop completion, cleared at next frame load. |
| `O_TX_IDLE` | OUT | 1 | comb. | HIGH | FIFO empty and transmitter idle. |
| `O_TX_FIFO_FULL` | OUT | 1 | comb. | HIGH | TX FIFO full. |
| `O_TX_FIFO_EMPTY` | OUT | 1 | comb. | HIGH | TX FIFO empty. |
| `O_TX_FIFO_ALMOST_FULL` | OUT | 1 | comb. | HIGH | TX FIFO almost full. |
| `O_TX_FIFO_COUNT` | OUT | 6 | comb. | — | TX FIFO occupancy (0..32). |
| `O_TX_OVF` | OUT | 1 | `I_CLK` | HIGH | Sticky TX FIFO overflow. |

## 6. Functional Blocks

**1. Baud enable generation.** A `uart_baud_gen` instance produces the one-cycle bit tick. Its enable is `busy & I_UART_EN`; its restart is the frame-load event; divisor inputs come from `I_BRG_DIV` / `I_BRG_WR_EN`. Bit period = `16 × BRG_DIV` UART clocks.

**2. Bit / stop counters.** The data-bit counter is reset at frame load and increments on every bit tick in START/DATA; the data-complete flag asserts on the N-th data tick **while the FSM is in DATA state** (not during START). The stop-bit counter is loaded to 1 at frame load and increments on every bit tick in STOP until the stop-complete flag (target = 1 or 2, latched at frame load).

**3. FSM control.** The FSM manages state transitions only (table below). It does not assign TXD, shift register, counters, parity or stop target.

| Current state | Condition | Next state |
|---|---|---|
| IDLE | frame-load event | START |
| IDLE | otherwise | IDLE |
| START | bit tick | DATA |
| START | otherwise | START |
| DATA | data-complete flag AND parity enabled (`I_MODE[1] = 1`) | PARITY |
| DATA | data-complete flag AND parity disabled (`I_MODE[1] = 0`) | STOP |
| DATA | otherwise | DATA |
| PARITY | bit tick | STOP |
| PARITY | otherwise | PARITY |
| STOP | stop-complete flag | IDLE |
| STOP | otherwise | STOP |

*Debug notes:*
- The data-complete flag requires `state == DATA` — it does not assert during START, so the start bit is not counted as a data bit.
- The `DATA → PARITY` transition checks the live `I_MODE[1]`; `I_MODE` must be stable during the frame.
- The stop-complete flag compares the stop counter against the latched `stop_target` (1 or 2).

**4. FIFO write / flush / overflow.** FIFO writes are accepted independent of `I_UART_EN` and the FIFO full flag. A rising edge on `I_TX_FIFO_CLR` produces a one-cycle flush pulse that empties the FIFO, clears the sticky overflow flag, and cancels a pending pop/start; an active frame is not aborted. A write while the FIFO is full is dropped and sets the sticky overflow flag.

**5. Data buffer pop.** A three-phase controller guarantees exactly one FIFO read per frame: WAIT (issue read when FIFO not empty, transmitter not busy, `I_UART_EN` high) → HOLD (capture the registered read data) → START (assert the frame-load event). The frame-load event is the common event used by the FSM, shift register, configuration latch and baud restart.

**6. Frame configuration.** At frame load the transmitter latches the parity bit (disabled → 0; enabled → XOR of data bits or its inverse) and the stop target (1 or 2).

**7. Transmit data generation.** The shift register is loaded with the FIFO word at frame load and shifts right once per data bit; the TXD multiplexer selects idle high, start low, `shift_reg[0]` in DATA, parity bit in PARITY, stop high.

**8. Status flags.** `O_TX_BUSY` covers start, data, parity and stop periods. `O_TX_DONE` is a level flag set at stop completion and cleared at the next frame load. `O_TX_IDLE` is high when the FIFO is empty and the transmitter is not busy. FIFO flags mirror the FIFO status. `O_TX_OVF` is sticky.

## 7. Frame Format

A frame consists of one low start bit, N data bits (LSB first), an optional parity bit, and 1 or 2 high stop bits.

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

![UART frame format](../diagrams/export/FIG12_uart_frame_format.png)

*UART frame format. The line is idle high. A frame starts with one low start bit (cycle -1), followed by N data bits (LSB first), an optional parity bit, and one or two high stop bits (cycle 8, or cycle 9 after a parity bit). The default 8N1 frame uses 8 data bits, no parity, and one stop bit.*

The parity bit and stop target are captured at frame load; the data width (`I_UART_DBITS`) and the parity-enable bit (`I_MODE[1]`, used for the `DATA → PARITY` decision) are decoded continuously. Keep `I_UART_DBITS`, `I_MODE` and `I_UART_EN` stable while a frame is active.

## 8. Reset and Initialization

`I_RST_N` (asynchronous, active low) leaves the transmitter idle, `O_TXD` high and the FIFO empty. FSM state = IDLE, pop controller = WAIT, `bit_cnt` = 0, `stop_cnt` = 1, parity = 0, stop target = 1, `O_TX_DONE` = 0, `O_TX_OVF` = 0. The baud generator resets its divisor to 326.

## 9. Operation Summary

1. Software writes `UART_TXD` → one-cycle `I_TX_WR_EN` → word stored in TX FIFO.
2. Pop controller fetches one word when the FIFO is non-empty, the transmitter is idle and `I_UART_EN` is high.
3. Frame-load event starts the frame: FSM → START, shift register loads, parity/stop latch, baud restart.
4. START drives TXD low; first bit tick → DATA.
5. DATA drives D0..D(N-1) LSB-first; data-complete flag on the last data tick.
6. Optional PARITY drives the parity bit for one bit period.
7. STOP drives 1 or 2 high bits; stop-complete flag on the last stop tick.
8. FSM returns to IDLE; `O_TX_DONE` asserts; next frame starts on the next FIFO pop.

Flush during an active frame empties the FIFO but does not abort the frame on the wire. Deasserting `I_UART_EN` mid-frame stops bit ticks and freezes the FSM; do not change `I_UART_EN` while a frame is active.

## 10. Related Specifications

| Specification | Relationship |
|---|---|
| `sync_fifo_spec.md` | TX FIFO read timing, flush, flags |
| `uart_baud_gen_spec.md` | Bit ticks, divisor update, enable/restart |
| `apb2reg_spec.md` | `UART_TXD` write push, `UART_STA` TX fields, `CSR[0]` flush |
| `uart_rx_spec.md` | Receive side of the same frame format / loopback partner |
| [`../02_architecture.md`](../02_architecture.md) | System block diagram (position of `uart_tx`) |
| [`../03_register_map.md`](../03_register_map.md) | `UART_TXD`, `UART_STA` TX fields, `UART_IF` TX flags |