# UART Baud-Rate Generator

## 1. Overview

`uart_baud_gen` is the UART baud-rate generator. The divisor is **programmed at 
runtime** through the `reg_uart_brg` register: `apb2reg` delivers the divisor 
value (`REG_UART_BRG[15:0]`, already synchronised into the UART clock domain by 
`rw_reg`) together with a one-cycle write pulse (`REG_UART_BRG_WEN`). The module 
is instantiated twice: once for TX and once for RX, each with its own 
enable/restart inputs.

- TX instance: consumes `O_TICK_1X` to shift out one bit per bit-period.
- RX instance: consumes `O_TICK_16X` to oversample each bit 16 times (the RX FSM 
  counts the 16x ticks and samples at the middle tick).

Both instances run on `UART_CLK` and are enabled **only while `reg_uart_en = 1`** 
or while the TX/RX core is busy.

## 2. Key Features

1. Programmable baud divisor (16-bit) loaded at runtime from the register block.
2. Shadow divisor prevents mid-frame changes from corrupting an active frame.
3. Writes of `0` are ignored, preserving the previous divisor.
4. Generates a 16x oversampling tick (`O_TICK_16X`) and a 1x bit tick 
   (`O_TICK_1X`).
5. `O_TICK_1X` is phase-locked to `O_TICK_16X` (derived, not independently 
   counted).
6. `I_RESTART` provides a clean phase reset at the start of a frame or start-bit 
   detection.
7. Asynchronous active-low reset (project convention).

## 3. Divisor Configuration
