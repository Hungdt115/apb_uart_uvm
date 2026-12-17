# 3. Register Map

Full bit-field details live in [design/apb2reg_spec.md](design/apb2reg_spec.md); this page is the condensed system-level map.

| Register | Offset | Access | Reset | Description |
|---|---|---|---|---|
| UART_EN | 0x00 | rw | 0x0000_0001 | UART enable (enabled by default) |
| UART_CSR | 0x04 | rw | 0x0000_0000 | Control & Status register |
| UART_STA | 0x08 | ro | 0x0000_0000 | Status register (driven by uart_top) |
| UART_MODE | 0x0C | rw | 0x0000_0000 | Frame configuration |
| UART_BRG | 0x10 | rw | 0x0000_0146 | Baud divisor (326 = 9600 bps @ 50 MHz) |
| UART_IE | 0x14 | rw | 0x0000_0000 | Interrupt Enable |
| UART_IF | 0x18 | ro | 0x0000_0000 | Interrupt Flags |
| UART_IFCLR | 0x1C | rw | 0x0000_0000 | Interrupt Flag Clear (W1C) |
| UART_TXD | 0x100 | wo | 0x0000_0000 | TX data — write pushes into the TX FIFO |
| UART_RXD | 0x200 | ro | 0x0000_0000 | RX data — read returns and pops the RX FIFO head |

*(0x20 removed — DBITS lives in UART_CSR[10:8].)*

## UART_EN (0x00, mask 0x1)

| Bit | Field | Description |
|---|---|---|
| 0 | EN | UART enable level (reset = 1) |

## UART_CSR (0x04, mask 0x7FF)

| Bits | Field | Access | Description |
|---|---|---|---|
| 0 | TX_FIFO_CLR | w1s | TX FIFO flush pulse (reads back 0) |
| 1 | RX_FIFO_CLR | w1s | RX FIFO flush pulse; also clears RX error/overflow flags and resets the receiver (reads back 0) |
| 2 | TX_EN | rw | TX enable level |
| 3 | RX_EN | rw | RX enable level |
| 4 | LOOPBACK_EN | rw | Route TXD to RX input; toggling flushes the RX FIFO |
| 5 | ERR_CLR | w1s | Clear sticky error flags (reads back 0) |
| 6 | IRQ_EN | rw | Global interrupt enable |
| 7 | AUTO_FLOW_EN | rw | Auto flow control enable |
| 10:8 | DBITS | rw | Data-bits select (encoding below) |

**DBITS encoding:**

| DBITS[2:0] | Data bits |
|---|---|
| 000 | 8 (default) |
| 001 | 5 |
| 010 | 6 |
| 011 | 7 |
| 100 | 9 |
| 101–111 | Reserved — treated as 8 |

## UART_MODE (0x0C, mask 0xF)

| Bit | Field | Description |
|---|---|---|
| 0 | STOP_BITS | 0 = 1 stop bit, 1 = 2 stop bits |
| 1 | PARITY_EN | Parity enable |
| 2 | PARITY_ODD | 0 = even, 1 = odd |
| 3 | — | Reserved (0) |

`MODE = 0` → 8N1.

## UART_STA (0x08, ro)

| Bits | Field | Description |
|---|---|---|
| 0 | TX_BUSY | TX shifter active |
| 1 | TX_IDLE | TX FIFO empty and shifter idle |
| 2 | TX_OVF | TX overflow (sticky) |
| 8:3 | TX_FIFO_COUNT | TX FIFO occupancy |
| 9 | TX_FIFO_FULL | TX FIFO full |
| 10 | TX_FIFO_EMPTY | TX FIFO empty |
| 11 | TX_FIFO_ALMOST_FULL | TX FIFO almost full |
| 16 | RX_BUSY | RX receiving a frame |
| 17 | RX_IDLE | RX idle (waiting for start bit) |
| 18 | RX_OVF | RX overflow (sticky) |
| 19 | RX_PARITY_ERR | Parity error (sticky) |
| 20 | RX_FRAME_ERR | Framing error (sticky) |
| 26:21 | RX_FIFO_COUNT | RX FIFO occupancy |
| 27 | RX_FIFO_FULL | RX FIFO full |
| 28 | RX_FIFO_EMPTY | RX FIFO empty |
| 29 | RX_FIFO_ALMOST_FULL | RX FIFO almost full |

## UART_IE (0x14, mask 0x3FF) / UART_IF (0x18, ro) / UART_IFCLR (0x1C, mask 0xFF)

| Bit | IE / IF name | Type | Description |
|---|---|---|---|
| 0 | TX_EMPTY | level | TX FIFO empty & transmitter idle |
| 1 | RX_READY | level | RX FIFO not empty |
| 2 | TX_OVF | sticky | TX FIFO overflow |
| 3 | RX_OVF | sticky | RX FIFO overflow |
| 4 | RX_PARITY_ERR | sticky | RX parity error |
| 5 | RX_FRAME_ERR | sticky | RX framing error |
| 6 | TX_ALMOST_FULL | level | TX FIFO almost full |
| 7 | RX_ALMOST_FULL | level | RX FIFO almost full |
| 8 | TX_DONE | level | Frame transmitted; deasserts at the next frame |
| 9 | RX_DONE | level | Frame received; deasserts at the next frame |

- `UART_IFCLR[7:0]` clears IF bits 0–7 (W1C). TX_DONE/RX_DONE are pure level flags — they deassert when the next frame starts.
- `UART_INT` asserts while any IF flag is set.

## UART_TXD (0x100, wo, mask 0x1FF)

| Bits | Field | Description |
|---|---|---|
| 8:0 | TX_DATA | Transmit data word (width via DBITS) |

## UART_RXD (0x200, ro)

| Bits | Field | Description |
|---|---|---|
| 8:0 | RX_DATA | Received data word (RX FIFO head) |
