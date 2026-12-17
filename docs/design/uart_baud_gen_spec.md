# UART Baud-Rate Generator

## 1. Overview

`uart_baud_gen` is the UART baud-rate generator. The divisor is **programmed at runtime** through the `reg_uart_brg` register: `apb2reg` delivers the divisor value (`REG_UART_BRG[15:0]`, already synchronised into the UART clock domain by `rw_reg`) together with a one-cycle write pulse (`REG_UART_BRG_WEN`). The module is instantiated twice: once for TX and once for RX, each with its own enable/restart inputs.

- TX instance: consumes `O_TICK_1X` to shift out one bit per bit-period.
- RX instance: consumes `O_TICK_16X` to oversample each bit 16 times (the RX FSM counts the 16x ticks and samples at the middle tick).

Both instances run on `UART_CLK` and are enabled **only while `reg_uart_en = 1`** or while the TX/RX core is busy.

## 2. Key Features

1. Programmable baud divisor (16-bit) loaded at runtime from the register block.
2. Shadow divisor prevents mid-frame changes from corrupting an active frame.
3. Writes of `0` are ignored, preserving the previous divisor.
4. Generates a 16x oversampling tick (`O_TICK_16X`) and a 1x bit tick (`O_TICK_1X`).
5. `O_TICK_1X` is phase-locked to `O_TICK_16X` (derived, not independently counted).
6. `I_RESTART` provides a clean phase reset at the start of a frame or start-bit detection.
7. Asynchronous active-low reset (project convention).

## 3. Divisor Configuration

The divisor is calculated from the UART clock frequency and the desired baud rate:

    BRG_DIV = round( UART_CLK / (BAUD_RATE × 16) )

The project's `UART_CLK` is **50 MHz**.

| Baud rate | BRG_DIV | Hex |
|---|---|---|
| 9600 (reset default) | 326 | 0x0146 |
| 19200 | 163 | 0x00A3 |
| 57600 | 54 | 0x0036 |
| 115200 | 27 | 0x001B |
| 921600 | 3 | 0x0003 |

- Constraint: `BRG_DIV ≥ 1`. A write of `0` is ignored — the shadow divisor keeps its previous value.
- Reset default: `P_DIV_RST = 326` (9600 bps @ 50 MHz), overridable via the `P_DIV_RST` parameter.
- The CPU should write `reg_uart_brg` only while the UART is idle (`tx_busy = 0`, `rx_busy = 0`).
- The write pulse (`I_BRG_WR_EN`) is internally delayed by one clock cycle before the shadow divisor update takes effect, ensuring the divisor value is fully stable on the bus.

## 4. Port List

| Signal | Dir | Width | Clock | Active | Description |
|---|---|---|---|---|---|
| `I_CLK` | IN | 1 | UART | — | UART clock (50 MHz in this project). |
| `I_RST_N` | IN | 1 | UART | LOW | Asynchronous reset, active low. |
| `I_BRG_DIV` | IN | 16 | UART | — | Divisor value from `REG_UART_BRG[15:0]`. |
| `I_BRG_WR_EN` | IN | 1 | UART | HIGH | One-cycle write pulse (`REG_UART_BRG_WEN`). |
| `I_ENABLE` | IN | 1 | UART | HIGH | Run enable. When 0, counters are reset and no ticks are generated. |
| `I_RESTART` | IN | 1 | UART | HIGH | Highest priority: clears both counters and the phase counter. |
| `O_TICK_16X` | OUT | 1 | UART | HIGH | One-cycle pulse, frequency `16 × BAUD_RATE` (one per `BRG_DIV` clocks). |
| `O_TICK_1X` | OUT | 1 | UART | HIGH | One-cycle pulse, frequency `BAUD_RATE`, asserted one clock after the 16th `O_TICK_16X` pulse of each bit-period. |

## 5. Functional Blocks

**Shadow divisor.** Loaded when `I_BRG_WR_EN` is high and `I_BRG_DIV != 0` (internally detected one cycle after the write pulse arrives). Reset value `P_DIV_RST = 326`. A shadow register keeps a mid-frame divisor change from corrupting the on-going frame.

**Main counter (`O_TICK_16X`).** Counts from 0 to `div_val - 1`, then wraps to 0 and emits a one-cycle `O_TICK_16X` pulse on the next cycle. Reset priorities (highest first): `I_RST_N` (async) > `I_RESTART` > `!I_ENABLE` > valid divisor write > counter hit > counting. `cnt` is 16 bits (max divisor 65535).

**Phase counter (`O_TICK_1X`).** Counts the 16x ticks within one bit-period (0..15). On the 16th tick (`os_cnt == 15`) it resets to 0 and emits `O_TICK_1X` one cycle later. `O_TICK_1X` is derived from `O_TICK_16X` (never counted independently), so the two ticks stay phase-locked. Bit-period = `16 × BRG_DIV` UART clocks.

## 6. Timing

![uart_baud_gen timing](../diagrams/export/FIG14_baud_gen_timing.png)

*uart_baud_gen timing with `BRG_DIV = 3` (abbreviated). The main counter increments until it reaches `div_val - 1`, then wraps and emits a one-cycle `O_TICK_16X` pulse. The phase counter increments on each 16x tick; after the 16th tick `os_cnt == 15` → `O_TICK_1X` pulses one cycle later and `os_cnt` resets to 0.*

## 7. Reset and Initialization

`I_RST_N` (active low, asynchronous) resets the module to the following state:

| Register | Reset value | Notes |
|---|---|---|
| `div_val` | `P_DIV_RST` (326) | Shadow divisor |
| `cnt` | `16'h0` | Main counter |
| `os_cnt` | `4'h0` | Phase counter |
| `O_TICK_16X` | `1'b0` | 16x tick output |
| `O_TICK_1X` | `1'b0` | 1x tick output |

After reset release, the generator is idle until `I_ENABLE` is asserted (requires `busy = 1` or `reg_uart_en = 1`).

## 8. Integration

| Attribute | TX instance | RX instance |
|---|---|---|
| `I_BRG_DIV` / `I_BRG_WR_EN` | Shared: `REG_UART_BRG[15:0]` / `REG_UART_BRG_WEN` from `apb2reg` | Same as TX |
| `I_ENABLE` | `tx_busy \| reg_uart_en` | `rx_busy \| reg_uart_en` |
| `I_RESTART` | `tx_start` (frame load) | `start_bit_detect` |
| `O_TICK_16X` | Unused | Used — RX FSM counts 0..15 and samples at tick 8 (mid-bit) |
| `O_TICK_1X` | Used — shifts one bit per bit-period | Optional |

Both instances must run only when `reg_uart_en = 1` or the respective core is busy. `I_ENABLE` must be driven as `busy | reg_uart_en` (idle + disabled → counters reset, no ticks).

## 9. Related Specifications

| Specification | Relationship |
|---|---|
| `apb2reg_spec.md` | `UART_BRG` register, `REG_UART_BRG_WEN` pulse |
| `rw_reg_spec.md` | Four-phase CDC for `REG_UART_BRG` |
| `uart_tx_spec.md` | TX instance: `I_RESTART = frame load`, uses `O_TICK_1X` |
| `uart_rx_spec.md` | RX instance: `I_RESTART = start edge`, uses `O_TICK_16X` |