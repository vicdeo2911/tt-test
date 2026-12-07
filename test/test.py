# SPDX-FileCopyrightText: © 2026 Victorius Deo Andila Dharmawan
# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

BAUD_CYCLES = 87  # 115200 baud @ 10 MHz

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


def make_ui(mode, rate=0, param=0):
    return ((param & 0x7) << 5) | ((rate & 0x7) << 2) | (mode & 0x3)


def make_uio_in(probe=0, rx=1):
    return ((rx & 1) << 1) | (probe & 1)


async def reset_dut(dut):
    clock = Clock(dut.clk, 100, unit="ns")  # 10 MHz
    cocotb.start_soon(clock.start())

    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = make_uio_in(probe=0, rx=1)  # UART_RX idle HIGH
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 3)


async def uart_send_byte(dut, byte, probe=0):
    """Send 1 byte on uio_in[1] (115200 8N1 @ 10 MHz)."""
    # Start bit (0)
    dut.uio_in.value = make_uio_in(probe=probe, rx=0)
    await ClockCycles(dut.clk, BAUD_CYCLES)
    # 8 data bits LSB first
    for i in range(8):
        bit = (byte >> i) & 1
        dut.uio_in.value = make_uio_in(probe=probe, rx=bit)
        await ClockCycles(dut.clk, BAUD_CYCLES)
    # Stop bit (1)
    dut.uio_in.value = make_uio_in(probe=probe, rx=1)
    await ClockCycles(dut.clk, BAUD_CYCLES)


async def uart_recv_byte(dut, timeout_cycles=5000):
    """Receive 1 byte from uio_out[2] (115200 8N1 @ 10 MHz)."""
    # Wait for start bit (0)
    for _ in range(timeout_cycles):
        await RisingEdge(dut.clk)
        if ((int(dut.uio_out.value) >> 2) & 1) == 0:
            break
    else:
        raise AssertionError("Timed out waiting for UART_TX start bit")

    # Sample in middle of bit 0 (1.5 bit periods after start edge)
    await ClockCycles(dut.clk, BAUD_CYCLES + BAUD_CYCLES // 2)
    val = 0
    for i in range(8):
        bit = (int(dut.uio_out.value) >> 2) & 1
        val |= bit << i
        await ClockCycles(dut.clk, BAUD_CYCLES)
    # Verify stop bit is 1
    stop = (int(dut.uio_out.value) >> 2) & 1
    assert stop == 1, f"UART_TX framing error: stop bit was 0 (byte=0x{val:02X})"
    return val


async def uart_recv_string(dut, length):
    chars = []
    for _ in range(length):
        b = await uart_recv_byte(dut)
        chars.append(chr(b))
    return "".join(chars)


@cocotb.test()
async def test_mode0_pwm_and_uart_override(dut):
    """Mode 0: Verify 8-bit PWM (DIP + UART 'D' override + 'R' release)."""
    await reset_dut(dut)
    assert int(dut.uio_oe.value) == 0xFC

    # DIP switch 50% duty (param=3 -> 128/256)
    dut.ui_in.value = make_ui(mode=0, rate=0, param=3)
    await ClockCycles(dut.clk, 2)

    high_count = 0
    for _ in range(256):
        uo = int(dut.uo_out.value)
        uio = int(dut.uio_out.value)
        pwm = (uio >> 3) & 1
        pwm_inv = (uio >> 4) & 1
        assert (uo & 0x7F) == HEX_SEG[4]
        assert ((uo >> 7) & 1) == pwm
        assert pwm_inv == (1 - pwm)
        high_count += pwm
        await RisingEdge(dut.clk)
    assert high_count == 128, f"Expected 128/256, got {high_count}/256"

    # Program exact 25% duty (64/256 -> 0x3F) via UART RX ('D' + 0x3F)
    await uart_send_byte(dut, ord("D"))
    await uart_send_byte(dut, 0x3F)
    await ClockCycles(dut.clk, 10)

    high_count = 0
    for _ in range(256):
        high_count += (int(dut.uio_out.value) >> 3) & 1
        await RisingEdge(dut.clk)
    assert high_count == 64, f"UART duty override failed: got {high_count}/256"

    # Release UART override ('R') -> returns to DIP 100% (param=7)
    dut.ui_in.value = make_ui(mode=0, rate=0, param=7)
    await uart_send_byte(dut, ord("R"))
    await ClockCycles(dut.clk, 10)

    high_count = 0
    for _ in range(256):
        high_count += (int(dut.uio_out.value) >> 3) & 1
        await RisingEdge(dut.clk)
    assert high_count == 256, f"Expected 256/256 after 'R', got {high_count}/256"


@cocotb.test()
async def test_mode1_logic_probe_uart_and_debouncer(dut):
    """Mode 1: Verify glitch auto-reports over UART_TX and debouncer filters bounces."""
    await reset_dut(dut)

    # Enter Mode 1 and clear latches
    dut.ui_in.value = make_ui(mode=1, param=0b001)
    await ClockCycles(dut.clk, 4)
    dut.ui_in.value = make_ui(mode=1, param=0b000)
    await ClockCycles(dut.clk, 4)

    # 7-seg shows mode '1' (probe data goes over UART_TX)
    assert (int(dut.uo_out.value) & 0x7F) == HEX_SEG[1]
    assert ((int(dut.uio_out.value) >> 3) & 1) == 0  # debounced=0

    # Start listening on UART_TX in parallel while injecting a brief 3-cycle glitch
    rx_task = cocotb.start_soon(uart_recv_string(dut, 5))
    dut.uio_in.value = make_uio_in(probe=1, rx=1)
    await ClockCycles(dut.clk, 3)
    dut.uio_in.value = make_uio_in(probe=0, rx=1)

    # Debouncer must ignore the 3-cycle bounce (stays 0)
    await ClockCycles(dut.clk, 5)
    assert ((int(dut.uio_out.value) >> 3) & 1) == 0, "Debouncer failed to filter 3-cycle bounce"

    # UART_TX must auto-report the latched pulse ("P:H\r\n" or "P:L\r\n")
    msg = await rx_task
    assert msg in ("P:H\r\n", "P:L\r\n"), f"Unexpected probe UART report: {msg!r}"

    # Holding PROBE_IN HIGH for >20 cycles must update debounced output to 1
    dut.uio_in.value = make_uio_in(probe=1, rx=1)
    await ClockCycles(dut.clk, 25)
    assert ((int(dut.uio_out.value) >> 3) & 1) == 1, "Debouncer did not settle HIGH"


@cocotb.test()
async def test_mode2_freq_counter_and_uart(dut):
    """Mode 2: Count 10 rising edges in 64-cycle gate window, verify 7-seg & UART_TX."""
    await reset_dut(dut)

    dut.ui_in.value = make_ui(mode=2, rate=0, param=0b000)

    # Wait until just after a gate_tick (uio_out[3] == 1)
    for _ in range(70):
        await RisingEdge(dut.clk)
        if (int(dut.uio_out.value) >> 3) & 1:
            break

    # Inject 10 clean rising edges (40 cycles < 64)
    for _ in range(10):
        dut.uio_in.value = make_uio_in(probe=1, rx=1)
        await ClockCycles(dut.clk, 2)
        dut.uio_in.value = make_uio_in(probe=0, rx=1)
        await ClockCycles(dut.clk, 2)

    # Wait for gate_tick to latch 0x000A
    for _ in range(40):
        await RisingEdge(dut.clk)
        if (int(dut.uio_out.value) >> 3) & 1:
            await ClockCycles(dut.clk, 2)
            break

    # Hold reading and verify all 4 hex nibbles (0, 0, 0, A) on 7-seg
    for nib_idx, expected_hex in [(0, 0xA), (1, 0x0), (2, 0x0), (3, 0x0)]:
        dut.ui_in.value = make_ui(mode=2, rate=0, param=(0b100 | nib_idx))
        await ClockCycles(dut.clk, 2)
        uo = int(dut.uo_out.value)
        assert (uo & 0x7F) == HEX_SEG[expected_hex], f"Nibble {nib_idx} mismatch"
        assert ((uo >> 7) & 1) == 0

    # Wait for any in-flight auto-TX to finish, then query via UART '?' -> "000A\r\n"
    await ClockCycles(dut.clk, 6000)
    rx_task = cocotb.start_soon(uart_recv_string(dut, 6))
    await uart_send_byte(dut, ord("?"))
    msg = await rx_task
    assert msg == "000A\r\n", f"Expected '000A\\r\\n' over UART, got {msg!r}"


@cocotb.test()
async def test_mode3_digital_sound_synth(dut):
    """Mode 3: Verify digital sound voices toggle audio_out and mute silences it."""
    await reset_dut(dut)

    # Voice 01 (Delta-Sigma Triangle Synth) toggles rapidly on uio_out[3]
    dut.ui_in.value = make_ui(mode=3, rate=0, param=0b001)
    await ClockCycles(dut.clk, 5)
    seen = set()
    for _ in range(2000):
        seen.add((int(dut.uio_out.value) >> 3) & 1)
        await RisingEdge(dut.clk)
    assert seen == {0, 1}, "Audio synth output did not toggle"

    # Mute (param[2]=1) forces audio_out == 0
    dut.ui_in.value = make_ui(mode=3, rate=0, param=0b101)
    await ClockCycles(dut.clk, 5)
    for _ in range(50):
        assert ((int(dut.uio_out.value) >> 3) & 1) == 0, "Mute did not silence audio_out"
        await RisingEdge(dut.clk)
