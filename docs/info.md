<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

**Pocket EE Bench Multi-Tool** is a standalone and UART-programmable 4-in-1 digital electronics lab utility in a 1×1 GF180 tile.

Pin directions are fixed (`uio_oe = 8'b1111_1100`): `uio[0]` (`PROBE_IN`) and `uio[1]` (`UART_RX`) are always 2-FF synchronized inputs, `uio[2]` (`UART_TX`) is always the 115200 baud 8N1 serial output (at 10 MHz clock), and `uio[7:3]` are always outputs.

### Modes (`ui_in[1:0]`, or UART `'M0'`–`'M3'`, `'M4'` = DIP)

- **Mode `00` — Programmable 8-bit PWM / Clock Generator + 1-bit ΔΣ Triangle DAC:**
  - `ui_in[4:2]` selects prescaler speed (39.1 kHz down to 2.38 Hz at 10 MHz).
  - `ui_in[7:5]` selects duty cycle (`1/8`–`8/8`, with `011` = exact 50% square wave), or send UART `'D'` + `<byte>` for full 256-step resolution (`0x00`–`0xFF`), and `'R'` to return to DIP switches.
  - Outputs: `uio[3]` = PWM, `uio[4]` = inverted PWM, `uio[5]` = 50% clock, `uio[6]` = 1-bit Delta-Sigma analog triangle wave (add a 1 kΩ + 100 nF RC filter for a smooth analog triangle wave).

- **Mode `01` — UART Glitch-Catching Logic Probe + Hardware Debouncer:**
  - Monitors `uio_in[0]` and automatically transmits an ASCII report over `UART_TX` (`P:H\r\n` / `P:L\r\n` when a glitch is latched, or `S:H\r\n` / `S:L\r\n` on manual trigger `ui_in[7]` or UART `'?'`).
  - `uio[3]` outputs a hardware-debounced version of `PROBE_IN` (16-cycle stability filter).
  - `ui_in[5]` clears latches; `ui_in[6]` selects rising-edge-only mode. 7-segment shows `1` with `DP` mirroring live `PROBE_IN`.

- **Mode `10` — 16-bit Frequency / Rising-Edge Counter:**
  - Counts rising edges on `uio_in[0]` over 8 gate windows (`64` cycles up to `8,388,608` cycles / ~0.84 s at 10 MHz).
  - Automatically streams the 4-digit ASCII hex count (`0000\r\n`–`FFFF\r\n`) over `UART_TX` on every gate window, and displays any of the 4 hex nibbles on the 7-segment display (`ui_in[6:5]` = nibble select, `ui_in[7]` = hold, `DP` = overflow).

- **Mode `11` — Digital Sound Synthesizer & Pattern Generator:**
  - Generates audible 1-bit digital sound on `uio[3]` (connect a piezo buzzer or Audio PMOD):
    - `ui_in[6:5] = 00`: C-major chiptune square-wave scale (C5–C6 at 10 MHz)
    - `ui_in[6:5] = 01`: 1-bit Delta-Sigma triangle synth voice
    - `ui_in[6:5] = 10`: 8-bit maximal-length LFSR retro noise
    - `ui_in[6:5] = 11`: Frequency sweep siren
  - `ui_in[4:2]` sets tempo/sweep speed; `ui_in[7]` mutes audio.

### UART Serial Commands (`uio[1]` RX / `uio[2]` TX, 115200 8N1 @ 10 MHz)
- `'?'` — Send instant ASCII status/reading over `UART_TX`
- `'C'` — Clear logic probe latches & frequency counter overflow
- `'D'` + `<byte>` — Set exact 8-bit PWM duty cycle (`0x00`–`0xFF`)
- `'R'` — Release UART duty override (return to DIP switches)
- `'M'` + `'0'`..`'3'` — Override mode via UART (`'M4'` returns to DIP switches)

## How to test

1. **PWM & Triangle DAC (`00`):** Set `ui_in = 0b011_000_00` (50% duty, 39.1 kHz). Probe `uio[3]` (PWM), `uio[4]` (`~PWM`), and `uio[6]` (ΔΣ triangle wave through an RC filter).
2. **UART Logic Probe (`01`):** Connect a 115200 8N1 serial terminal to `uio[2]` (`UART_TX`) and `uio[1]` (`UART_RX`). Toggle `uio[0]` and observe `P:H`/`P:L` reports; send `'?'` for live status or `'C'` to clear.
3. **16-bit Freq Counter (`10`):** Feed a clock into `uio[0]` and read the 4-digit hex count on `UART_TX` or the 7-segment display.
4. **Digital Sound (`11`):** Connect a piezo buzzer or Audio PMOD to `uio[3]` and cycle `ui_in[6:5]` through the 4 synth voices.

## External hardware

- Works standalone on the Tiny Tapeout demo board.
- Optional: USB-UART adapter (or demo board RP2040) on `uio[1]`/`uio[2]`, piezo buzzer or Audio PMOD on `uio[3]`, or a 1 kΩ + 100 nF RC filter on `uio[6]` for the analog triangle wave.
