![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Pocket EE Bench Multi-Tool (`tt_um_vicdeo_ee_multitool`)

A **standalone & UART-programmable 4-in-1 digital electronics lab ASIC** in Verilog for **Tiny Tapeout GF180 (`1x1` tile)**. Combines an 8-bit PWM/clock + 1-bit ΔΣ analog triangle generator, a UART glitch-catching logic probe + hardware debouncer, a 16-bit frequency counter with serial readout, and a 4-voice digital sound synthesizer.

- **Shuttle / PDK:** Tiny Tapeout GF180 (`gf180mcuD`, `1x1` tile)
- **Top Module:** `tt_um_vicdeo_ee_multitool` ([src/project.v](src/project.v))
- **Nominal Clock:** 10 MHz (115200 baud 8N1 UART, -0.22% error)
- **Datasheet:** [docs/info.md](docs/info.md)
- **Interactive 3D/2D Layout Viewer:** [GitHub Pages GDS Viewer](https://vicdeo2911.github.io/tt-test/)

---

## Architecture Overview

```mermaid
flowchart LR
    UI["DIP Switches<br/>ui_in[7:0]"] --> CTRL["Mode / Rate / Param<br/>+ UART Override"]
    RX["UART_RX<br/>uio_in[1]"] --> PARSER["115200 8N1 RX<br/>Command Parser"]
    PARSER --> CTRL
    CLK["clk (10 MHz)"] --> PRE["23-bit Shared<br/>Prescaler"]
    UIO0["PROBE_IN<br/>uio_in[0]"] --> SYNC["2-FF Synchronizer<br/>+ Edge Detect"]

    PRE --> M0["Mode 00<br/>8-bit PWM +<br/>1-bit ΔΣ Triangle"]
    SYNC --> M1["Mode 01<br/>UART Logic Probe<br/>+ Debouncer"]
    PRE --> M2["Mode 10<br/>16-bit Frequency<br/>Counter"]
    SYNC --> M2
    PRE --> M3["Mode 11<br/>4-Voice Digital<br/>Sound Synth"]

    M0 --> TX["115200 8N1<br/>UART_TX Formatter"]
    M1 --> TX
    M2 --> TX
    M3 --> TX

    M0 --> MUX["Output Mux +<br/>7-Segment Decoder"]
    M1 --> MUX
    M2 --> MUX
    M3 --> MUX
    CTRL --> MUX

    TX --> TXPIN["UART_TX<br/>uio_out[2]"]
    MUX --> UO["7-Segment + DP<br/>uo_out[7:0]"]
    MUX --> UIO["Bench Outputs<br/>uio_out[7:3]"]
```

---

## UART Serial Interface (`115200 baud, 8N1 @ 10 MHz`)

- **`uio[1]` = `UART_RX`** (always input, idle HIGH)
- **`uio[2]` = `UART_TX`** (always output, idle HIGH)

| Command (`UART_RX`) | Action |
| :--- | :--- |
| `'?'` | Transmit instant ASCII status/reading over `UART_TX` |
| `'C'` | Clear logic probe latches and frequency counter overflow |
| `'D'` + `<byte>` | Program exact 8-bit PWM duty cycle (`0x00` = 0%, `0x7F` = 50%, `0xFF` = 100%) |
| `'R'` | Release UART duty override (return PWM duty to DIP switches) |
| `'M'` + `'0'`..`'3'` | Override active mode via UART (`'M4'` returns mode to DIP switches) |

**Automatic `UART_TX` Output Formats:**
- **Mode `01` (Logic Probe):** Sends `P:H\r\n` or `P:L\r\n` automatically on the first latched glitch, or `S:H\r\n` / `S:L\r\n` when queried.
- **Mode `10` (16-bit Freq Counter):** Streams 4-digit ASCII hex (`0000\r\n`–`FFFF\r\n`) on every gate window.
- **Modes `00` / `11`:** Streams 4-digit hex status on `'?'`.

---

## Modes (`ui_in[1:0]`)

### Mode `00` — 8-bit PWM / Clock Gen + 1-bit ΔΣ Triangle DAC
- `ui_in[4:2]` (`RATE`): PWM frequency from **39.1 kHz** (`000`) down to **2.38 Hz** (`111`) at 10 MHz.
- `ui_in[7:5]` (`PARAM`): Duty cycle `1/8`–`8/8` (`011` = exact 50%), or full 256-step duty via UART `'D'` + `<byte>`.
- `uio[3]` = `pwm_out`, `uio[4]` = `~pwm_out`, `uio[5]` = 50% clock, `uio[6]` = **1-bit ΔΣ Triangle Wave** (add a 1 kΩ + 100 nF RC filter for a smooth analog triangle wave).

### Mode `01` — UART Glitch-Catching Logic Probe + Hardware Debouncer
- Probe status & glitches are sent over `UART_TX` (`uio[2]`); 7-segment displays `1` with `DP` showing live `PROBE_IN`.
- `uio[3]` outputs a **hardware-debounced** version of `PROBE_IN` (filters mechanical switch bounce <16 cycles).
- `ui_in[5]` = clear latches, `ui_in[6]` = rising-edge-only, `ui_in[7]` = rising-edge manual UART status send.

### Mode `10` — 16-bit Frequency / Rising-Edge Counter
- `ui_in[4:2]` (`RATE`): Gate window from **64 cycles** (`000`) up to **8,388,608 cycles** (`111`, ~0.84 s @ 10 MHz).
- `ui_in[6:5]` selects which of the 4 hex nibbles (`[3:0]`, `[7:4]`, `[11:8]`, `[15:12]`) appears on the 7-segment display; `ui_in[7]` = hold; `DP` = 16-bit overflow.

### Mode `11` — 4-Voice Digital Sound Synthesizer (`audio_out` on `uio[3]`)
Connect a piezo buzzer or Tiny Tapeout Audio PMOD to `uio[3]`:
- `ui_in[6:5] = 00`: **C-Major Chiptune Scale** (C5–C6 square wave @ 10 MHz)
- `ui_in[6:5] = 01`: **1-bit ΔΣ Triangle Synth** (softer NES-triangle tone)
- `ui_in[6:5] = 10`: **Retro LFSR Noise** (8-bit maximal-length PRBS)
- `ui_in[6:5] = 11`: **Frequency Sweep Siren**
- `ui_in[4:2]` sets tempo/sweep speed; `ui_in[7]` mutes audio.

---

## Pinout Summary (`uio[7:0]`, `uio_oe = 8'b1111_1100`)

| Pin | Dir | Mode `00` (PWM) | Mode `01` (Probe) | Mode `10` (Freq) | Mode `11` (Sound) |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `uio[0]` | **IN** | `PROBE_IN` | `PROBE_IN` | `PROBE_IN` | `PROBE_IN` |
| `uio[1]` | **IN** | `UART_RX` | `UART_RX` | `UART_RX` | `UART_RX` |
| `uio[2]` | OUT | `UART_TX` | `UART_TX` | `UART_TX` | `UART_TX` |
| `uio[3]` | OUT | `pwm_out` | `probe_debounced` | `gate_tick` | `audio_out` |
| `uio[4]` | OUT | `pwm_inv` | `latched_pulse` | `freq_ovf` | `tone_sq` |
| `uio[5]` | OUT | `clk_div2` | `latched_high` | `probe_sync` | `lfsr_reg[0]` |
| `uio[6]` | OUT | `tri_dac_out` | `latched_low` | `freq_latched[0]` | `step_cnt[0]` |
| `uio[7]` | OUT | `pwm_cnt[7]` | `probe_sync` | `freq_latched[1]` | `step_cnt[1]` |

---

## Verification

Verified via `cocotb` ([test/test.py](test/test.py)) covering 8-bit PWM + UART `'D'`/`'R'` override, UART Logic Probe auto-TX + debouncer bounce rejection, 16-bit Frequency Counter + `'?'` UART readout, and Digital Sound Synthesizer + mute.
