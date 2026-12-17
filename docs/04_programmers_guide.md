# 4. Programmer's Guide

## Reset defaults

After reset the UART is ready to run with a sane default configuration:

| Item | Default |
|---|---|
| UART_EN | 1 (enabled) |
| UART_BRG | 326 → 9600 bps @ 50 MHz |
| UART_MODE | 0 → 8N1 |
| UART_CSR[10:8] DBITS | 0 → 8 data bits |
| FIFOs | Empty |
| IE / IF | All zeros, no interrupt enabled |

## Initialization flow

1. (Optional) `UART_EN = 0` to pause the UART while configuring.
2. Write `UART_BRG` for the target baud rate (see table below). Write while TX/RX are idle.
3. Write `UART_MODE` (parity/stop bits) and `UART_CSR[10:8]` DBITS (5–9).
4. Flush both FIFOs: write `UART_CSR = 0x3` (`TX_FIFO_CLR` + `RX_FIFO_CLR` are self-clearing).
5. `UART_EN = 1`.
6. Enable wanted interrupts in `UART_IE`, then set `UART_CSR[6]` `IRQ_EN = 1`.

## Transmit flow

1. Check `UART_STA[9]` `TX_FIFO_FULL` (or `TX_FIFO_COUNT`) for space.
2. Write each data word to `UART_TXD` — each write pushes one word into the TX FIFO; transmission starts automatically when the transmitter is idle.
3. Wait for completion by polling `UART_STA[1]` `TX_IDLE`, or by interrupt: `TX_DONE_IF[8]` (per frame, level) / `TX_EMPTY_IF[0]` (all data drained).

Notes:

- FIFO writes are accepted while `UART_EN = 0` (pre-load allowed); frames only start when enabled.
- Writing while the FIFO is full sets the sticky `TX_OVF` flag.
- Frame settings (DBITS/MODE) are latched at frame load — do not change them while a frame is active.

## Receive flow

1. Wait for data: poll `UART_STA[26:21]` `RX_FIFO_COUNT > 0` or enable `RX_READY_IE[1]`.
2. Read `UART_RXD` — the read returns the FIFO head and **pops** it.
3. If `RX_PARITY_ERR` / `RX_FRAME_ERR` are set, handle or discard the word.
4. Clear sticky errors with `UART_CSR[5]` `ERR_CLR` (write 1).

Notes:

- A read of `UART_RXD` when the FIFO is empty returns the last head value without popping.
- `UART_RXD` is read-only; reading has no side effects other than the pop.

## Flush

- `UART_CSR[0] = 1` — TX flush: clears the FIFO and the sticky overflow flag; cancels a pending pop but does **not** abort a frame already on the wire.
- `UART_CSR[1] = 1` — RX flush: clears the RX FIFO, its sticky overflow flag and both RX error flags, and returns the receiver to idle (an active frame is aborted).
- Both bits are w1s — they auto-clear and read back 0.

## Interrupt model

- `UART_IF` flags are **level** signals: bits 0–7 are sticky and cleared via `UART_IFCLR` (write 1 per bit); bits 8/9 (`TX_DONE`/`RX_DONE`) deassert automatically at the next frame.
- `UART_INT` asserts while any `UART_IF` flag is set.
- Current RTL does not gate `UART_INT` by `UART_IE` / `IRQ_EN` — software should mask in the interrupt handler via `UART_IE` or rely on `IRQ_EN` support in future revisions.

## Loopback

`UART_CSR[4] = 1` routes the internal TXD to the RX input for self-test. Toggling this bit flushes the RX FIFO and resets the receiver, preventing stale bytes.

## Baud divisor table (UART_CLK = 50 MHz)

| Baud rate | BRG_DIV |
|---|---|
| 9600 (default) | 326 (0x0146) |
| 19200 | 163 (0x00A3) |
| 57600 | 54 (0x0036) |
| 115200 | 27 (0x001B) |
| 921600 | 3 (0x0003) |

`BRG_DIV = round(UART_CLK / (BAUD_RATE × 16))`; a write of 0 is ignored.
