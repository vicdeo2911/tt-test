<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

**Pocket EE Bench Multi-Tool** is a compact 4-in-1 digital bench instrument designed for everyday electronic engineering lab work on a breadboard or the Tiny Tapeout demo board.

All bidirectional pin directions are fixed (`uio[0]` is always an input with a 2-flip-flop synchronizer; `uio[7:1]` are always outputs) to prevent accidental bus contention when probing external circuits.

Use `ui_in[1:0]` to select one of four modes:

### Mode `00`: Programmable PWM & Clock Generator
Generates an 8-step PWM waveform, its complement (for differential / H-bridge testing), and a 50% duty base clock.
- `ui_in[4:2]` (`rate`): Frequency prescaler (at 10 MHz clock, PWM frequency ranges from **1.25 MHz** down to **1.19 Hz**).
- `ui_in[7:5]` (`param`): Duty cycle from **1/8 (12.5%)** (`000`) to **8/8 (100%)** (`111`). Setting `011` gives an exact **50% square wave**.
- **7-segment display (`uo_out[6:0]`)**: Shows `1`–`8` corresponding to the selected duty cycle (`n/8`), with `DP` (`uo_out[7]`) mirroring `pwm_out`.
- **Outputs (`uio_out[7:1]`)**: `uio[1]` = PWM, `uio[2]` = inverted PWM, `uio[3]` = 50% clock, `uio[7:4]` = divider taps.

### Mode `01`: Glitch-Catching Logic Probe
Monitors an external digital signal on `uio_in[0]` and latches brief pulses that are too fast to see on an LED.
- `ui_in[5]`: Clear latched indicators (`HIGH`, `LOW`, `PULSE`).
- `ui_in[6]`: Edge mode (`0` = latch both rising & falling edges, `1` = latch rising edges only).
- `ui_in[7]`: Hold (freezes latched state).
- **7-segment display**: Shows **`P`** when a pulse/glitch has been latched, otherwise **`H`** (steady high) or **`L`** (steady low). `DP` shows the live synchronized level of `uio_in[0]`.
- **Outputs**: `uio[1]` = `latched_pulse`, `uio[2]` = `latched_high`, `uio[3]` = `latched_low`, `uio[4]` = pulse event, `uio[5]` = live `probe_sync`, `uio[6]` = rising edge, `uio[7]` = falling edge.

### Mode `10`: Frequency / Rising-Edge Counter
Counts rising edges on `uio_in[0]` over a selectable gate window and latches an 8-bit count (`0x00`–`0xFF`) with overflow detection.
- `ui_in[4:2]` (`rate`): Gate window from **64 cycles** (`000`) up to **8,388,608 cycles** (`111`, ~0.84 s at 10 MHz).
- `ui_in[5]`: Display nibble select (`0` = low nibble `count[3:0]`, `1` = high nibble `count[7:4]`).
- `ui_in[6]`: Clear counter and overflow flag.
- `ui_in[7]`: Hold latched reading so you can inspect both hex nibbles.
- **7-segment display**: Displays the selected hex nibble (`0`–`F`), with `DP` indicating overflow (`count > 255`).

### Mode `11`: Digital Test Pattern Generator
Generates clean 7-bit digital test patterns on `uio_out[7:1]` for testing oscilloscopes, logic analyzers, and breadboard buses.
- `ui_in[4:2]` (`rate`): Pattern step rate.
- `ui_in[6:5]` (`pat_sel`):
  - `00`: 7-bit binary up-counter
  - `01`: 7-bit walking-1 ring counter
  - `10`: Alternating checkerboard (`1010101` / `0101010`)
  - `11`: 8-bit maximal-length LFSR pseudo-random bit sequence (PRBS)
- `ui_in[7]`: Pause stepping.
- **7-segment display**: Shows the lower 4 bits of the current pattern in hex (`0`–`F`), with `DP` toggling as a step heartbeat.

## How to test

1. **PWM / Clock Gen**: Set `ui_in[1:0] = 00`, `ui_in[4:2] = 111` (slowest rate), `ui_in[7:5] = 011` (50% duty). The 7-segment display shows `4` and `DP` + `uio[1]` blink at ~1.2 Hz (at 10 MHz clock). Connect an oscilloscope or RC low-pass filter to `uio[1]` at faster rates (`rate = 010` or `011`) to verify duty-cycle control.
2. **Logic Probe**: Set `ui_in[1:0] = 01`. Toggle `uio_in[0]` with a jumper wire or external signal; the 7-segment display switches from `L`/`H` to `P` when a transition occurs. Pulse `ui_in[5]` high to clear the latch.
3. **Frequency Counter**: Set `ui_in[1:0] = 10` and feed a digital clock into `uio_in[0]`. Adjust `ui_in[4:2]` until `DP` (overflow) turns off, then read the low and high hex nibbles using `ui_in[5]`.
4. **Pattern Generator**: Set `ui_in[1:0] = 11` and cycle `ui_in[6:5]` through `00`–`11` while observing `uio_out[7:1]` on a logic analyzer or LED bar.

## External hardware

- Works standalone on the Tiny Tapeout demo board using the onboard DIP switches (`ui_in`) and 7-segment display (`uo_out`).
- Optional: jumper wire or oscilloscope/logic-analyzer probe on `uio[0]` (input) and `uio[7:1]` (outputs), or a simple RC low-pass filter on `uio[1]` to turn the PWM output into an analog DC reference voltage.
