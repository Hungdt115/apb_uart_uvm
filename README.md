# APB UART Controller

APB4 UART controller IP: ten memory-mapped registers, TX/RX FIFOs (depth 32), programmable data width 5–9 bits, 16x oversampling receiver, interrupt support and loopback mode. The design resets into a usable state (9600 bps, 8N1).

## Features

- APB4 slave interface with ACK-based PREADY
- 10 memory-mapped registers with per-register write masks
- Programmable frame: 5/6/7/8/9 data bits, parity none/even/odd, 1/2 stop bits
- TX/RX FIFOs (depth 32) with flush and overflow flags
- 16x oversampling receiver with start-bit validation
- Interrupt flags (IE/IF/IFCLR) + `UART_INT` output; internal loopback mode

## Quick start (simulation)

```bash
cd sim
csh run_all.csh
```

## Documentation

| Document | Content |
|---|---|
| [01 Introduction](docs/01_introduction.md) | Overview, features, block diagram |
| [02 Architecture](docs/02_architecture.md) | Module hierarchy, port list, clock domains |
| [03 Register Map](docs/03_register_map.md) | Register map and bit fields |
| [04 Programmer's Guide](docs/04_programmers_guide.md) | Firmware configuration flows |
| [05 Theory of Operation](docs/05_theory_of_operation.md) | TX/RX/baud behavior |

Per-module specifications: [docs/design/](docs/design/)
