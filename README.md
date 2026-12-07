![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Pocket EE Bench Multi-Tool (`tt_um_vicdeo_ee_multitool`)

A compact **4-in-1 digital electronics lab utility** implemented in Verilog for **Tiny Tapeout GF180 (`1x1` tile)**. Designed to be genuinely useful on a breadboard or the Tiny Tapeout demo board during electronic engineering labs — combining a programmable PWM/clock generator, a glitch-catching logic probe, a frequency/edge counter, and a digital test pattern generator in ~60 flip-flops.

- **Shuttle / PDK:** Tiny Tapeout GF180 (`gf180mcuD`, `1x1` tile)
- **Top Module:** `tt_um_vicdeo_ee_multitool` ([src/project.v](src/project.v))
- **Nominal Clock:** 10 MHz (scales cleanly across 1 MHz – 50 MHz)
- **Datasheet:** [docs/info.md](docs/info.md)
- **Interactive 3D/2D Layout Viewer:** [GitHub Pages GDS Viewer](https://vicdeo2911.github.io/tt-test/)

---

## Architecture Overview

```mermaid
flowchart LR
    UI["DIP Switches<br/>ui_in[7:0]"] --> CTRL["Mode / Rate / Param<br/>Decoder"]
    CLK["clk (10 MHz)"] --> PRE["23-bit Shared<br/>Prescaler"]
    UIO0["External Probe<br/>uio_in[0]"] --> SYNC["2-FF Synchronizer<br/>+ Edge Detector"]

    PRE --> M0["Mode 00<br/>8-Step PWM &<br/>Clock Divider"]
    SYNC --> M1["Mode 01<br/>Glitch-Catching<br/>Logic Probe"]
    PRE --> M2["Mode 10<br/>8-bit Frequency /<br/>Edge Counter"]
    SYNC --> M2
    PRE --> M3["Mode 11<br/>7-bit Test Pattern<br/>Generator"]

    M0 --> MUX["Output Mux +<br/>7-Segment Decoder"]
    M1 --> MUX
    M2 --> MUX
    M3 --> MUX
    CTRL --> MUX

    MUX --> UO["7-Segment + DP<br/>uo_out[7:0]"]
    MUX --> UIO["Bench Outputs<br/>uio_out[7:1]"]
```

### Hardware Safety Feature
Bidirectional pin directions are **hard-wired (`uio_oe = 8'b1111_1110`)**:
- `uio[0]` is **always an input** (`PROBE_IN`), protected by a 2-flip-flop synchronizer to prevent metastability when probing asynchronous external signals.
- `uio[7:1]` are **always outputs**, eliminating any risk of accidental bus contention when switching modes on a live breadboard.

---

## Quick Control Reference (`ui_in[7:0]`)

| Switch Bits | Name | Function |
| :--- | :--- | :--- |
| `ui_in[1:0]` | `MODE` | `00`: PWM/Clock Gen · `01`: Logic Probe · `10`: Freq Counter · `11`: Pattern Gen |
| `ui_in[4:2]` | `RATE` | 8-step prescaler speed (Modes `00`, `11`) or gate window duration (Mode `10`) |
| `ui_in[7:5]` | `PARAM` | Mode-specific parameter (see each mode below) |

---

## Detailed Mode Guide

### Mode `00` — Programmable PWM & Clock Generator
Generates an 8-step PWM signal, its exact complement (for differential or H-bridge testing), and a 50% duty square wave.

- **`PARAM` (`ui_in[7:5]` — Duty Cycle):** `duty = (PARAM + 1) / 8`
  - `000` = 12.5% (`1/8`) · `001` = 25% (`2/8`) · `010` = 37.5% (`3/8`) · **`011` = 50% (`4/8`, exact square wave)**
  - `100` = 62.5% (`5/8`) · `101` = 75% (`6/8`) · `110` = 87.5% (`7/8`) · `111` = 100% (`8/8`, DC HIGH)
- **7-Segment (`uo_out[6:0]`):** Displays `1`–`8` corresponding to the selected duty (`n/8`).
- **Decimal Point (`uo_out[7]`):** Mirrors live `pwm_out`.

| `RATE` (`ui_in[4:2]`) | Prescaler | PWM Freq @ 10 MHz | Typical EE Lab Use |
| :---: | :---: | :---: | :--- |
| `000` | ÷ 1 | **1.25 MHz** | High-speed digital clock / RF testing |
| `001` | ÷ 4 | **312.5 kHz** | Switching converter / fast PWM DAC |
| `010` | ÷ 16 | **78.1 kHz** | RC-filtered analog DC reference |
| `011` | ÷ 64 | **19.5 kHz** | Ultrasonic / op-amp filter testing |
| `100` | ÷ 256 | **4.88 kHz** | Audio tone / passive RC filter lab |
| `101` | ÷ 4,096 | **305 Hz** | Buzzer / motor & actuator PWM |
| `110` | ÷ 65,536 | **19.1 Hz** | Slow oscilloscope trigger / strobe |
| `111` | ÷ 1,048,576 | **1.19 Hz** | Visible LED blink / manual inspection |

**Breadboard Tip (Instant Analog DAC):** Connect a **1 kΩ resistor** from `uio[1]` to a **100 nF capacitor** to GND (`fc ≈ 1.6 kHz`), set `RATE = 010` (78.1 kHz), and step `PARAM` from `000` to `111` to get 8 clean DC voltage steps from `1/8 VDD` to `VDD`.

---

### Mode `01` — Glitch-Catching Logic Probe
Monitors `uio_in[0]` and latches brief transitions (as short as 1–2 clock cycles) that are invisible to the naked eye.

| Switch | Bit | Function |
| :--- | :---: | :--- |
| `CLEAR` | `ui_in[5]` | `1` clears `latched_pulse`, `latched_high`, and `latched_low` |
| `EDGE_ONLY` | `ui_in[6]` | `0` = latch both rising & falling edges · `1` = latch rising edges only |
| `HOLD` | `ui_in[7]` | `1` = freeze current latched state |

- **7-Segment (`uo_out[6:0]`):**
  - **`P`** — Pulse / glitch latched!
  - **`H`** — Steady logic HIGH
  - **`L`** — Steady logic LOW
- **Decimal Point (`uo_out[7]`):** Live synchronized level of `uio_in[0]` (always updates even while `P` is latched).

---

### Mode `10` — Frequency / Rising-Edge Counter
Counts rising edges on `uio_in[0]` over a selectable gate window and latches an 8-bit result (`0x00`–`0xFF`) with overflow detection.

| Switch | Bit | Function |
| :--- | :---: | :--- |
| `NIBBLE_SEL` | `ui_in[5]` | `0` = display low hex nibble `count[3:0]` · `1` = display high hex nibble `count[7:4]` |
| `CLEAR` | `ui_in[6]` | `1` = reset counter, latched reading, and overflow flag |
| `HOLD` | `ui_in[7]` | `1` = freeze latched reading while you flip `NIBBLE_SEL` to read both digits |

- **7-Segment (`uo_out[6:0]`):** Displays hex digit `0`–`F` for the selected nibble.
- **Decimal Point (`uo_out[7]`):** Lights up on **overflow** (`count > 255` — switch to a faster `RATE` gate window).

| `RATE` (`ui_in[4:2]`) | Gate Window (cycles) | Gate Time @ 10 MHz | Max Un-overflowed Freq (`255` counts) |
| :---: | :---: | :---: | :---: |
| `000` | 64 | 6.4 µs | ~39.8 MHz (Nyquist-limited to `< f_clk / 2`) |
| `001` | 256 | 25.6 µs | ~9.96 MHz (Nyquist-limited to `< f_clk / 2`) |
| `010` | 1,024 | 102.4 µs | ~2.49 MHz |
| `011` | 4,096 | 409.6 µs | ~622 kHz |
| `100` | 16,384 | 1.64 ms | ~155.6 kHz |
| `101` | 65,536 | 6.55 ms | ~38.9 kHz |
| `110` | 1,048,576 | 104.9 ms | ~2.43 kHz |
| `111` | 8,388,608 | 838.9 ms | ~304 Hz (~1.19 Hz per count) |

**Formula:** `f_in ≈ count / T_gate = count × f_clk / N_cycles`.

---

### Mode `11` — Digital Test Pattern Generator
Outputs clean 7-bit digital stimulus patterns on `uio_out[7:1]` for verifying logic analyzers, oscilloscopes, and breadboard wiring.

| Switch | Bit(s) | Function |
| :--- | :---: | :--- |
| `PAT_SEL` | `ui_in[6:5]` | `00`: Binary Up-Counter · `01`: Walking-1 Ring · `10`: Alternating `1010101`/`0101010` · `11`: 8-bit Maximal-Length LFSR PRBS (`x⁸+x⁶+x⁵+x⁴+1`, seed `0xA5`) |
| `PAUSE` | `ui_in[7]` | `1` = pause pattern stepping |

- **7-Segment (`uo_out[6:0]`):** Live hex readout (`0`–`F`) of the lower 4 pattern bits `pat_out[3:0]`.
- **Decimal Point (`uo_out[7]`):** Toggles on every pattern step (heartbeat).

---

## Pinout Summary (`uio[7:0]`)

| Pin | Dir | Mode `00` (PWM) | Mode `01` (Probe) | Mode `10` (Freq) | Mode `11` (Pattern) |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `uio[0]` | **IN** | `PROBE_IN` | `PROBE_IN` | `PROBE_IN` | `PROBE_IN` |
| `uio[1]` | OUT | `pwm_out` | `latched_pulse` | `gate_tick` | `pat_out[0]` |
| `uio[2]` | OUT | `pwm_inv` (`~pwm_out`) | `latched_high` | `freq_ovf_latched` | `pat_out[1]` |
| `uio[3]` | OUT | `clk_div2` (50% clk) | `latched_low` | `probe_sync` | `pat_out[2]` |
| `uio[4]` | OUT | `prescale_cnt[3]` | `probe_pulse_ev` | `freq_latched[0]` | `pat_out[3]` |
| `uio[5]` | OUT | `pwm_cnt[0]` | `probe_sync` | `freq_latched[1]` | `pat_out[4]` |
| `uio[6]` | OUT | `pwm_cnt[1]` | `probe_rising` | `freq_latched[2]` | `pat_out[5]` |
| `uio[7]` | OUT | `pwm_cnt[2]` | `probe_falling` | `freq_latched[3]` | `pat_out[6]` |

---

## Verification & Simulation

The design is verified with a `cocotb` testbench ([test/test.py](test/test.py), [test/tb.v](test/tb.v)) that tests all 4 modes:
1. `test_mode0_pwm_generator` — Verifies fixed `uio_oe == 0xFE`, duty cycles (`1/8`, `4/8`, `6/8`, `8/8`), `pwm_inv == ~pwm_out`, and 7-segment + `DP` outputs.
2. `test_mode1_logic_probe` — Verifies steady `L` / `H`, 2-cycle glitch latching (`P` + `latched_pulse`), live `DP`, and `clear`.
3. `test_mode2_frequency_counter` — Injects exactly 10 rising edges within a 64-cycle gate window and verifies latched count `0x0A` across both hex nibbles (`A` and `0`) with `hold`.
4. `test_mode3_pattern_generator` — Verifies Binary Counter, `pause`, Walking-1 ring wrap-around, Alternating Checkerboard, and LFSR PRBS progression.

To run locally (Linux / macOS / WSL with `iverilog` and Python):
```bash
cd test
pip install -r requirements.txt
make -B
```
On GitHub, [.github/workflows/test.yaml](.github/workflows/test.yaml) runs this suite automatically on every push alongside the Tiny Tapeout `gds` and `docs` workflows.
