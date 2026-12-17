# Synchronous FIFO

## 1. Overview

`sync_fifo` is a single-clock (synchronous) FIFO used as the data buffer inside 
`uart_tx` and `uart_rx`. Because both producer and consumer operate on the same 
clock, no clock-domain-crossing logic is required. The FIFO uses a dual-port RAM 
with read-first behavior, read/write pointers, and an occupancy counter.

- In `uart_tx`: APB writes push words into the FIFO; the TX pop controller pops
  one word per frame and the baud engine times the shifter onto `TXD`.
- In `uart_rx`: the RX FSM pushes a received word into the FIFO (in its `PUSH`
  state); APB reads pop words out.

The FIFO is parameterisable in width (`DW`) and depth (`DEPTH`, power of two), 
and provides `FULL`, `EMPTY`, `ALMOST_FULL`, and `ALMOST_EMPTY` flags for flow 
control and interrupt generation.

## 2. Key Features

1. Single-clock synchronous operation; no CDC logic inside the FIFO.
2. Parameterisable data width (`DW`) and depth (`DEPTH`, power of two).
3. Registered read data (`O_RD_DATA`) — valid one cycle after a successful read.
4. Combinational FIFO head (`O_PEEK`) — zero-latency read for consumers that 
   cannot tolerate the 1-cycle registered latency.
5. Full, empty, almost-full, and almost-empty flags derived combinationally from 
   a registered occupancy counter (`O_COUNT`).
6. Synchronous reset (`I_RST`, active low) and synchronous flush (`I_CLR`, active 
   high); RAM contents are not cleared by either.
7. Safe simultaneous read/write — the read frees a slot, the write fills one; 
   empty + read + write returns the concurrently written word (bypass).

## 3. Block Diagram

![sync_fifo block diagram](../diagrams/export/FIG09_sync_fifo_block.png)

*sync_fifo block diagram. A dual-port RAM is written on the producer side and 
read on the consumer side. Write/read pointers and an occupancy counter drive 
the full, empty, almost-full, and almost-empty flags. `O_PEEK` taps the RAM 
output combinationally; `O_RD_DATA` is registered.*

## 4. Parameters

| Parameter | Default | Description |
|---|---|---|
| DW | 8 | Data width in bits (parameter default). `uart_tx`/`uart_rx` instantiate DW = `DATA_BITS` = 9. |
| DEPTH | 16 | Number of entries (must be a power of two). |
| ALMOST_FULL_TH | DEPTH-2 | Assert `O_ALMOST_FULL` when `count >= ALMOST_FULL_TH`. |
| ALMOST_EMPTY_TH | 2 | Assert `O_ALMOST_EMPTY` when `count <= ALMOST_EMPTY_TH`. |
| AW | $clog2(DEPTH) | Address width (derived). |

> All parameters are compile-time; `DEPTH` must be a power of two so that pointer 
> wrap is a simple MSB toggle.

## 5. Port List

### Clock & Reset

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| I_CLK | IN | — | — | — | Single clock for both write and read sides. |
| I_RST | IN | — | — | LOW | Synchronous reset, active low. Clears pointers and count; RAM contents are not cleared. |
| I_CLR | IN | — | — | HIGH | Synchronous flush; when 1, pointers and count reset to 0 on the next `I_CLK` edge. |

### Write Interface (producer)

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| I_WR_EN | IN | — | I_CLK | HIGH | Write enable. Ignored when `O_FULL = 1` (unless a simultaneous read frees a slot). |
| I_WR_DATA | IN | [DW-1:0] | I_CLK | — | Data to write. Captured on `I_CLK` when the write is accepted. |

### Read Interface (consumer)

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| I_RD_EN | IN | — | I_CLK | HIGH | Read enable. Ignored when `O_EMPTY = 1` (unless a simultaneous write fills a slot). |
| O_RD_DATA | OUT | [DW-1:0] | I_CLK | — | Data at the current read pointer. Valid on the cycle **after** a successful read (registered output). |
| O_PEEK | OUT | [DW-1:0] | I_CLK | — | Combinational FIFO head (`mem[rptr]`). Valid immediately; no pop required. |

### Status Flags

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| O_FULL | OUT | — | I_CLK | HIGH | FIFO is full (`count == DEPTH`). |
| O_EMPTY | OUT | — | I_CLK | HIGH | FIFO is empty (`count == 0`). |
| O_ALMOST_FULL | OUT | — | I_CLK | HIGH | `count >= ALMOST_FULL_TH`. Use for back-pressure / TX interrupt. |
| O_ALMOST_EMPTY | OUT | — | I_CLK | HIGH | `count <= ALMOST_EMPTY_TH`. Available for refill flow control; `uart_rx` leaves it unconnected. |
| O_COUNT | OUT | [AW:0] | I_CLK | — | Current occupancy (0 .. DEPTH). |

## 6. Operation

### 6.1 Write

A write is accepted when `I_WR_EN = 1` and either the FIFO is not full, or a 
simultaneous read frees a slot. On acceptance, `I_WR_DATA` is stored at 
`mem[wptr]`, `wptr` increments, and `count` updates accordingly. If `I_WR_EN = 1` 
while the FIFO is full and no read is happening, the write is silently dropped; 
the caller must check `O_FULL` before asserting `I_WR_EN`.

### 6.2 Read

A read is accepted when `I_RD_EN = 1` and either the FIFO is not empty, or a 
simultaneous write fills a slot. On acceptance, `O_RD_DATA` captures the current 
RAM output (or the concurrently written word in the empty + read + write bypass 
case), `rptr` increments, and `count` updates accordingly. If `I_RD_EN = 1` while 
the FIFO is empty and no write is happening, the read is ignored; `O_RD_DATA` 
retains its previous value.

`O_PEEK` always reflects the current FIFO head combinationally, regardless of 
read/write activity.

### 6.3 Flags

All flags are derived combinationally from the registered occupancy counter:

| Flag | Condition |
|---|---|
| `O_FULL` | `count == DEPTH` |
| `O_EMPTY` | `count == 0` |
| `O_ALMOST_FULL` | `count >= ALMOST_FULL_TH` |
| `O_ALMOST_EMPTY` | `count <= ALMOST_EMPTY_TH` |

### 6.4 Simultaneous read/write

The FIFO supports concurrent `I_WR_EN` and `I_RD_EN` in the same cycle. The 
behavior depends on the current state:

| `O_FULL` | `O_EMPTY` | Behavior |
|---|---|---|
| 0 | 0 | Write accepted, read accepted; `count` unchanged. |
| 1 | 0 | Read accepted (frees a slot), write accepted; `count` unchanged. |
| 0 | 1 | Write accepted (fills a slot), read accepted; returns the newly written word (bypass). `count` unchanged. |
| 1 | 1 | Impossible (cannot be full and empty simultaneously). |

### 6.5 Reset and flush

`I_RST` (active low, synchronous) and `I_CLR` (active high, synchronous) both 
reset `wptr`, `rptr`, and `count` to 0 on the next `I_CLK` edge. All flags update 
accordingly. RAM contents are **not** cleared by either.

## 7. Timing

![sync_fifo timing](../diagrams/export/FIG10_sync_fifo_timing.png)

*sync_fifo read/write timing. A write captures `I_WR_DATA` at the rising clock 
edge. `O_RD_DATA` is registered and valid one cycle after a successful read. 
`O_PEEK` is combinational and always reflects the current FIFO head. The 
waveform also shows the **bypass case**: when the FIFO is empty and a read 
coincides with a write, `O_RD_DATA` returns the newly written word directly 
(bypassing the RAM).*

> The timing of write/read relative to the flags is fully determined by the 
> combinational flag generation: `O_FULL` and `O_EMPTY` update in the same cycle 
> as `count`, which is itself registered.

## 8. Usage in uart_tx and uart_rx

### 8.1 uart_tx (APB to TXD)

APB writes push words into the FIFO. The TX pop controller pops one word per frame
when the FIFO is non-empty, the transmitter is idle and `UART_EN` is high; the
baud generator only supplies the bit ticks (`O_TICK_1X`). `O_ALMOST_FULL` is
routed to the `TX_ALMOST_FULL` interrupt flag so software stops writing before
overflow. `O_EMPTY` is also used as part of the TX idle condition.

### 8.2 uart_rx (RXD to APB)

The RX FSM pushes the completed word into the FIFO in its `PUSH` state (the FIFO
write enable is asserted only there; one write per frame). APB reads pop words
out. `!O_EMPTY` (FIFO not empty) drives the "RX data available" interrupt flag
(`UART_IF[1] RX_READY`); `O_ALMOST_EMPTY` is left unconnected in `uart_rx`.
`O_FULL` indicates RX overflow: the incoming word is dropped and the sticky
overflow flag (`UART_STA[18] RX_OVF`) is set.

## 9. Integration Guide

- **In `uart_tx`**: connect the producer side to the APB write channel; connect
  the consumer side to the TX pop controller.
- **In `uart_rx`**: connect the producer side to the RX FSM (`PUSH` state);
  connect the consumer side to the APB read channel.
- **`O_PEEK`** is intended for consumers that need same-cycle data (e.g. APB
  read-back of the RX FIFO head).
- **`I_CLR`** is driven by the TX/RX flush pulses from `UART_CSR` (`TX_FIFO_CLR`
  = CSR[0], `RX_FIFO_CLR` = CSR[1]); in `uart_top` the RX flush is ORed with the
  loopback-toggle auto-flush.

## 10. Glossary

| Term | Meaning |
|---|---|
| FIFO | First-In, First-Out buffer |
| DW | Data width |
| AW | Address width |
| Read-first | RAM read returns the value stored before the simultaneous write |
| Bypass | Reading the concurrently written word when FIFO is empty + read + write |
| Registered output | Output captured in a flip-flop, valid one cycle after the event |
| Combinational output | Output driven directly from logic, valid in the same cycle |