# 5. Theory of Operation

## Frame format

A UART frame consists of:

```text
Idle  Start   Data bits (LSB first)   Parity    Stop   Idle
  1     0     D0 D1 ... D(N-1)        (opt)      1      1
```

- Start bit: 0, one bit period
- Data bits: 5–9, LSB first (`UART_CSR[10:8]` DBITS; default 8)
- Parity: none / even / odd (`UART_MODE[1]` = `PARITY_EN`, `UART_MODE[2]` = `PARITY_ODD`; odd requires both set)
- Stop bits: 1 or 2 (`UART_MODE[0]`)

Frame settings are latched when a frame starts and must remain stable during the frame.

## Baud generation

Each of `uart_tx` and `uart_rx` owns a `uart_baud_gen` instance on `UART_CLK`:

- Divisor: `BRG_DIV = round(UART_CLK / (BAUD_RATE × 16))` — a shadow register loaded on `REG_UART_BRG_WEN` (a write of 0 is ignored).
- `O_TICK_16X`: one-cycle pulse every `BRG_DIV` clocks (16 × baud rate).
- `O_TICK_1X`: one-cycle pulse per bit-period, one clock after the 16th 16x tick — used by TX.
- `I_RESTART` re-aligns the phase at frame start; `I_ENABLE` gates the generator (`busy & UART_EN`) — when disabled the counters reset and no tick is generated. Disabling `UART_EN` mid-frame stops the ticks and halts the frame.

## Transmit path

1. Software writes `UART_TXD`; the word lands in the TX FIFO (`sync_fifo`, depth 32) on the `REG_UART_TX_WEN` pulse.
2. The pop controller fetches one word per frame in three phases — pop → hold → start — and issues the frame-load event.
3. The FSM (`S_IDLE → S_START → S_DATA → S_PARITY → S_STOP`) drives the frame: start bit (0), data bits LSB-first from the shift register on each `w_cken`, optional parity, stop bit(s) (1).
4. `O_TX_DONE` asserts (level) when the stop phase completes and holds until the next frame loads.
5. Flush (`CSR[0]`) clears the FIFO, cancels a pending pop, and clears the overflow flag — an in-flight frame is not aborted.

## Receive path

1. In `S_IDLE` the receiver watches the synchronised `RXD` for a falling edge (2-FF synchroniser).
2. On a start edge the baud phase restarts; the start bit is validated at its midpoint. A false start returns to `S_IDLE`.
3. Data bits are sampled at the middle of each bit period using the 16x oversampling tick (mid-sample at tick 8 of 16), shifted in LSB-first.
4. Parity is checked when enabled; the stop bit is validated (framing error if low).
5. The completed word is pushed into the RX FIFO (`S_PUSH`), and `O_RX_DONE` asserts (level) until the next start edge.
6. Sticky error flags (`RX_OVF`, `RX_PARITY_ERR`, `RX_FRAME_ERR`) are cleared by `CSR[5]` `ERR_CLR` or RX flush.

## FIFOs

Both FIFOs are `sync_fifo` instances: depth 32, 9-bit words, registered read data (pop → data valid one `UART_CLK` cycle later), full/empty/almost-full/count flags, synchronous flush. The RX path reads the FIFO head through `O_PEEK` so the APB read returns the word and pops in the same access.

## Reset

Asynchronous active-low `RST_N`: FSM → idle, TXD → 1, counters/shift registers/overflow flags → 0, FIFOs and baud generators reset through their own inputs; baud divisor returns to 326 (9600 bps @ 50 MHz).
