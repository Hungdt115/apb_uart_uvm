# 1. Introduction

APB UART is a UART controller accessed over an APB4 slave interface. The top module `uart_top` pairs an APB protocol FSM (`apb_slave`) with an address decoder (`apb2reg`) that exposes ten memory-mapped registers, plus the transmit and receive cores (`uart_tx`, `uart_rx`) with their FIFOs and baud generators.

![System block diagram](diagrams/export/FIG01_system_block.png)

## Key features

- APB4 slave interface with ACK-based PREADY
- 10 memory-mapped registers (EN, CSR, STA, MODE, BRG, IE, IF, IFCLR, TXD, RXD)
- Dual clock domains (APB ↔ UART) with CDC-synchronised write registers
- Programmable data width: 5/6/7/8/9 bits per frame (`UART_CSR[10:8]` DBITS)
- Programmable frame format: parity (none/even/odd) and stop bits (1/2)
- TX FIFO and RX FIFO (depth 32) with flush and overflow flags
- 16x oversampling receiver with start-bit validation
- Interrupt support: 10 flags (IE/IF/IFCLR registers) plus a `UART_INT` output
- Internal loopback mode for self-test

## Document set

| Document | Content |
|---|---|
| [02_architecture.md](02_architecture.md) | Block diagram, clock domains, module relationships |
| [03_register_map.md](03_register_map.md) | Register map and bit fields |
| [04_programmers_guide.md](04_programmers_guide.md) | Firmware configuration flows |
| [05_theory_of_operation.md](05_theory_of_operation.md) | TX/RX/baud behavior |
| [design/](design/) | Per-module specifications (`apb2reg`, `uart_tx`, `uart_rx`, `uart_baud_gen`, `sync_fifo`, `rw_reg`, `apb_slave`) |
