# SPDX-FileCopyrightText: © 2026 Victorius Deo Andila Dharmawan
# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

HEX_SEG = {
    0x0: 0b0111111,
    0x1: 0b0000110,
    0x2: 0b1011011,
    0x3: 0b1001111,
    0x4: 0b1100110,
    0x5: 0b1101101,
    0x6: 0b1111101,
    0x7: 0b0000111,
    0x8: 0b1111111,
    0x9: 0b1101111,
    0xA: 0b1110111,
    0xB: 0b1111100,
    0xC: 0b0111001,
    0xD: 0b1011110,
    0xE: 0b1111001,
    0xF: 0b1110001,
}

SEG_P = 0b1110011
SEG_H = 0b1110110
SEG_L = 0b0111000


def make_ui(mode, rate=0, param=0):
    return ((param & 0x7) << 5) | ((rate & 0x7) << 2) | (mode & 0x3)


async def reset_dut(dut):
    clock = Clock(dut.clk, 100, unit="ns")  # 10 MHz
    cocotb.start_soon(clock.start())

    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


@cocotb.test()
async def test_mode0_pwm_generator(dut):
    """Mode 0: Verify PWM duty cycles, complementary output, and 7-seg display."""
    await reset_dut(dut)

    # Check fixed IO direction: uio[0] input, uio[7:1] outputs
    assert int(dut.uio_oe.value) == 0xFE

    for param, expected_high in [(0, 1), (3, 4), (5, 6), (7, 8)]:
        dut.ui_in.value = make_ui(mode=0, rate=0, param=param)
        await ClockCycles(dut.clk, 1)

        # Sample one full 8-cycle PWM period
        high_count = 0
        for _ in range(8):
            uo = int(dut.uo_out.value)
            uio = int(dut.uio_out.value)
            seg = uo & 0x7F
            dp = (uo >> 7) & 0x1
            pwm = (uio >> 1) & 0x1
            pwm_inv = (uio >> 2) & 0x1

            assert seg == HEX_SEG[param + 1], f"7-seg mismatch for param={param}"
            assert dp == pwm, "DP must mirror pwm_out"
            assert pwm_inv == (1 - pwm), "pwm_inv must complement pwm_out"
            high_count += pwm
            await RisingEdge(dut.clk)

        assert high_count == expected_high, (
            f"Duty mismatch for param={param}: got {high_count}/8, expected {expected_high}/8"
        )


@cocotb.test()
async def test_mode1_logic_probe(dut):
    """Mode 1: Verify steady L/H, glitch latching (P), hold, and clear."""
    await reset_dut(dut)

    # Clear latches in Mode 1 while probe_in is LOW
    dut.uio_in.value = 0x00
    dut.ui_in.value = make_ui(mode=1, param=0b001)  # clear=1
    await ClockCycles(dut.clk, 4)

    # Release clear, keep probe LOW -> should show 'L', DP=0
    dut.ui_in.value = make_ui(mode=1, param=0b000)
    await ClockCycles(dut.clk, 4)
    uo = int(dut.uo_out.value)
    assert (uo & 0x7F) == SEG_L
    assert ((uo >> 7) & 1) == 0

    # Inject a brief 2-cycle HIGH glitch on uio_in[0]
    dut.uio_in.value = 0x01
    await ClockCycles(dut.clk, 2)
    dut.uio_in.value = 0x00
    await ClockCycles(dut.clk, 5)

    # Pulse must stay latched ('P') even though live DP is back to 0
    uo = int(dut.uo_out.value)
    uio = int(dut.uio_out.value)
    assert (uo & 0x7F) == SEG_P, "Expected latched 'P' after glitch"
    assert ((uo >> 7) & 1) == 0, "Expected live DP=0 after glitch ends"
    assert ((uio >> 1) & 1) == 1, "Expected uio[1] latched_pulse=1"

    # Hold probe steady HIGH, clear latch, release clear -> should show 'H', DP=1
    dut.uio_in.value = 0x01
    dut.ui_in.value = make_ui(mode=1, param=0b001)  # clear=1
    await ClockCycles(dut.clk, 4)
    dut.ui_in.value = make_ui(mode=1, param=0b000)
    await ClockCycles(dut.clk, 4)
    uo = int(dut.uo_out.value)
    assert (uo & 0x7F) == SEG_H
    assert ((uo >> 7) & 1) == 1


@cocotb.test()
async def test_mode2_frequency_counter(dut):
    """Mode 2: Feed a known number of rising edges in a 64-cycle gate window."""
    await reset_dut(dut)

    # Mode 2, rate=0 (64-cycle gate window), clear first
    dut.ui_in.value = make_ui(mode=2, rate=0, param=0b010)  # clear=1
    await ClockCycles(dut.clk, 2)
    dut.ui_in.value = make_ui(mode=2, rate=0, param=0b000)

    # Wait until just after a gate_tick (uio_out[1] == 1) to start cleanly
    for _ in range(70):
        await RisingEdge(dut.clk)
        if (int(dut.uio_out.value) >> 1) & 1:
            break

    # Generate exactly 10 clean rising edges (2 cycles high, 2 cycles low = 40 cycles < 64)
    for _ in range(10):
        dut.uio_in.value = 0x01
        await ClockCycles(dut.clk, 2)
        dut.uio_in.value = 0x00
        await ClockCycles(dut.clk, 2)

    # Wait for gate_tick to latch the count
    for _ in range(40):
        await RisingEdge(dut.clk)
        if (int(dut.uio_out.value) >> 1) & 1:
            await ClockCycles(dut.clk, 1)
            break

    # Hold reading so we can check both nibbles
    dut.ui_in.value = make_ui(mode=2, rate=0, param=0b100)  # hold=1, nibble=0 (low)
    await ClockCycles(dut.clk, 2)
    uo_low = int(dut.uo_out.value)
    assert (uo_low & 0x7F) == HEX_SEG[0xA], f"Expected low nibble 0xA, got uo=0x{uo_low:02X}"
    assert ((uo_low >> 7) & 1) == 0, "Overflow DP should be 0"

    # Switch to high nibble (should be 0x0)
    dut.ui_in.value = make_ui(mode=2, rate=0, param=0b101)  # hold=1, nibble=1 (high)
    await ClockCycles(dut.clk, 2)
    uo_high = int(dut.uo_out.value)
    assert (uo_high & 0x7F) == HEX_SEG[0x0], f"Expected high nibble 0x0, got uo=0x{uo_high:02X}"


@cocotb.test()
async def test_mode3_pattern_generator(dut):
    """Mode 3: Verify Counter, Walking-1, Checkerboard, LFSR, and Pause."""
    await reset_dut(dut)

    # 3a: Binary counter (pat_sel=00, rate=0)
    dut.ui_in.value = make_ui(mode=3, rate=0, param=0b000)
    await ClockCycles(dut.clk, 1)
    p0 = (int(dut.uio_out.value) >> 1) & 0x7F
    await ClockCycles(dut.clk, 1)
    p1 = (int(dut.uio_out.value) >> 1) & 0x7F
    assert p1 == ((p0 + 1) & 0x7F), f"Counter failed: {p0} -> {p1}"

    # 3b: Pause (param[2]=1)
    dut.ui_in.value = make_ui(mode=3, rate=0, param=0b100)
    await ClockCycles(dut.clk, 1)
    held = (int(dut.uio_out.value) >> 1) & 0x7F
    await ClockCycles(dut.clk, 5)
    assert ((int(dut.uio_out.value) >> 1) & 0x7F) == held, "Pause did not freeze pattern"

    # 3c: Walking-1 ring counter (pat_sel=01)
    dut.ui_in.value = make_ui(mode=3, rate=0, param=0b001)
    await ClockCycles(dut.clk, 1)
    seen = set()
    for _ in range(7):
        w = (int(dut.uio_out.value) >> 1) & 0x7F
        assert w in {1, 2, 4, 8, 16, 32, 64}, f"Invalid walking-1 state: 0b{w:07b}"
        seen.add(w)
        await RisingEdge(dut.clk)
    assert len(seen) == 7, "Walking-1 must visit all 7 bit positions"

    # 3d: Alternating checkerboard (pat_sel=10)
    dut.ui_in.value = make_ui(mode=3, rate=0, param=0b010)
    await ClockCycles(dut.clk, 1)
    c0 = (int(dut.uio_out.value) >> 1) & 0x7F
    await ClockCycles(dut.clk, 1)
    c1 = (int(dut.uio_out.value) >> 1) & 0x7F
    assert {c0, c1} == {0b1010101, 0b0101010}, f"Checkerboard mismatch: {c0:07b}, {c1:07b}"

    # 3e: LFSR PRBS (pat_sel=11) - verify non-zero & changing
    dut.ui_in.value = make_ui(mode=3, rate=0, param=0b011)
    await ClockCycles(dut.clk, 1)
    vals = set()
    for _ in range(16):
        vals.add((int(dut.uio_out.value) >> 1) & 0x7F)
        await RisingEdge(dut.clk)
    assert len(vals) > 8, "LFSR should produce diverse pseudo-random values"
