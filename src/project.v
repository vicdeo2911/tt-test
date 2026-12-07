/*
 * Copyright (c) 2026 Victorius Deo Andila Dharmawan
 * SPDX-License-Identifier: Apache-2.0
 *
 * Pocket EE Bench Multi-Tool v2 (Tiny Tapeout GF180 1x1)
 * Standalone + UART-Programmable (115200 baud 8N1 @ 10 MHz)
 *
 * Modes (selected via ui_in[1:0], or overridden via UART 'M0'..'M3', 'M4'=DIP):
 *   2'b00 : Programmable 8-bit PWM / Clock Generator + 1-bit Delta-Sigma Triangle Wave
 *   2'b01 : Glitch-Catching Logic Probe (UART TX reporting) + Hardware Debouncer
 *   2'b10 : 16-bit Frequency / Rising-Edge Counter (UART TX + 7-seg hex nibbles)
 *   2'b11 : Digital Sound Synthesizer & Pattern Generator (Scale, Tri-DAC, LFSR Noise, Siren)
 *
 * UART RX Commands (uio_in[1], 115200 8N1):
 *   '?'           : Transmit instant ASCII status / reading over UART_TX (uio_out[2])
 *   'C'           : Clear logic probe latches and frequency counter overflow
 *   'D' + <byte>  : Set exact 8-bit PWM duty cycle (0x00=0% .. 0x7F=50% .. 0xFF=100%)
 *   'R'           : Release UART PWM duty override (return to DIP switches)
 *   'M' + '0'..'3': Override active mode via UART ('M4' returns to DIP switches)
 */

`default_nettype none

module tt_um_vicdeo_ee_multitool (
    input  wire [7:0] ui_in,    // Dedicated inputs (DIP switches)
    output wire [7:0] uo_out,   // Dedicated outputs (7-segment display + DP)
    input  wire [7:0] uio_in,   // IOs: Input path  (uio_in[0]=PROBE_IN, uio_in[1]=UART_RX)
    output wire [7:0] uio_out,  // IOs: Output path (uio_out[2]=UART_TX, uio_out[7:3]=bench outs)
    output wire [7:0] uio_oe,   // IOs: Enable path (0=input, 1=output)
    input  wire       ena,      // Always 1 when the design is powered
    input  wire       clk,      // System clock (nominal 10 MHz)
    input  wire       rst_n     // Active-low synchronous reset
);

    // -------------------------------------------------------------------------
    // Fixed IO direction: uio[0]=PROBE_IN, uio[1]=UART_RX are ALWAYS inputs.
    // uio[2]=UART_TX and uio[7:3] are ALWAYS outputs.
    // -------------------------------------------------------------------------
    assign uio_oe = 8'b1111_1100;

    // Silence unused-signal linter warnings
    wire _unused = &{ena, uio_in[7:2], 1'b0};

    // UART timing constants (115200 baud @ 10 MHz -> 87 cycles/bit, -0.22% error)
    localparam [6:0] BAUD_MAX  = 7'd86;
    localparam [6:0] BAUD_HALF = 7'd43;

    // DIP switch control fields
    wire [2:0] rate  = ui_in[4:2];
    wire [2:0] param = ui_in[7:5];

    // UART override registers (updated by UART RX parser below)
    reg [1:0] uart_mode;
    reg       uart_mode_en;
    reg [7:0] uart_duty;
    reg       uart_duty_en;
    reg       uart_cmd_query;
    reg       uart_cmd_clear;

    wire [1:0] mode = uart_mode_en ? uart_mode : ui_in[1:0];

    // -------------------------------------------------------------------------
    // 1. Shared 23-bit Prescaler Counter
    // -------------------------------------------------------------------------
    reg [22:0] prescale_cnt;

    always @(posedge clk) begin
        if (!rst_n) begin
            prescale_cnt <= 23'd0;
        end else begin
            prescale_cnt <= prescale_cnt + 23'd1;
        end
    end

    // Single-cycle step tick for PWM (Mode 0)
    reg pwm_tick;
    always @(*) begin
        case (rate)
            3'd0:    pwm_tick = 1'b1;                             // PWM = 39.1 kHz @ 10 MHz
            3'd1:    pwm_tick = (prescale_cnt[1:0]  == 2'h3);     // 9.77 kHz
            3'd2:    pwm_tick = (prescale_cnt[3:0]  == 4'hF);     // 2.44 kHz
            3'd3:    pwm_tick = (prescale_cnt[5:0]  == 6'h3F);    // 610 Hz
            3'd4:    pwm_tick = (prescale_cnt[7:0]  == 8'hFF);    // 152.6 Hz
            3'd5:    pwm_tick = (prescale_cnt[9:0]  == 10'h3FF);  // 38.1 Hz
            3'd6:    pwm_tick = (prescale_cnt[11:0] == 12'hFFF);  // 9.54 Hz
            default: pwm_tick = (prescale_cnt[13:0] == 14'h3FFF); // 2.38 Hz
        endcase
    end

    // Single-cycle gate window tick for 16-bit Frequency Counter (Mode 2)
    reg gate_tick;
    always @(*) begin
        case (rate)
            3'd0:    gate_tick = (prescale_cnt[5:0]  == 6'h3F);    // 64 cycles (fast sim)
            3'd1:    gate_tick = (prescale_cnt[7:0]  == 8'hFF);    // 256 cycles
            3'd2:    gate_tick = (prescale_cnt[9:0]  == 10'h3FF);  // 1024 cycles
            3'd3:    gate_tick = (prescale_cnt[11:0] == 12'hFFF);  // 4096 cycles
            3'd4:    gate_tick = (prescale_cnt[13:0] == 14'h3FFF); // 16384 cycles
            3'd5:    gate_tick = (prescale_cnt[15:0] == 16'hFFFF); // 65536 cycles
            3'd6:    gate_tick = (prescale_cnt[19:0] == 20'hFFFFF);// 1048576 cycles (~0.105s)
            default: gate_tick = (prescale_cnt[22:0] == 23'h7FFFFF);// 8388608 cycles (~0.839s)
        endcase
    end

    // Single-cycle tempo tick for Audio Synth melody/sweep (Mode 3)
    reg tempo_tick;
    always @(*) begin
        case (rate)
            3'd0:    tempo_tick = (prescale_cnt[7:0]  == 8'hFF);    // fast sim
            3'd1:    tempo_tick = (prescale_cnt[15:0] == 16'hFFFF); // ~152 Hz
            3'd2:    tempo_tick = (prescale_cnt[17:0] == 18'h3FFFF);// ~38 Hz
            3'd3:    tempo_tick = (prescale_cnt[19:0] == 20'hFFFFF);// ~9.5 Hz
            3'd4:    tempo_tick = (prescale_cnt[20:0] == 21'h1FFFFF);// ~4.8 Hz
            3'd5:    tempo_tick = (prescale_cnt[21:0] == 22'h3FFFFF);// ~2.4 Hz
            default: tempo_tick = (prescale_cnt[22:0] == 23'h7FFFFF);// ~1.2 Hz
        endcase
    end

    // -------------------------------------------------------------------------
    // 2. External Input Synchronizers (PROBE_IN on uio_in[0], UART_RX on uio_in[1])
    // -------------------------------------------------------------------------
    reg probe_sync1, probe_sync2, probe_prev;
    reg rx_sync1, rx_sync2;

    always @(posedge clk) begin
        if (!rst_n) begin
            probe_sync1 <= 1'b0;
            probe_sync2 <= 1'b0;
            probe_prev  <= 1'b0;
            rx_sync1    <= 1'b1;
            rx_sync2    <= 1'b1;
        end else begin
            probe_sync1 <= uio_in[0];
            probe_sync2 <= probe_sync1;
            probe_prev  <= probe_sync2;
            rx_sync1    <= uio_in[1];
            rx_sync2    <= rx_sync1;
        end
    end

    wire probe_rising  =  probe_sync2 & ~probe_prev;
    wire probe_falling = ~probe_sync2 &  probe_prev;

    // -------------------------------------------------------------------------
    // 3. Mode 0: Programmable 8-bit PWM + 1-bit Delta-Sigma Triangle Wave
    // -------------------------------------------------------------------------
    reg [7:0] pwm_cnt;
    reg [5:0] tri_phase;
    reg [5:0] tri_sigma;
    reg       tri_dac_out;

    wire [7:0] dip_duty = (param == 3'd7) ? 8'hFF : {param, 5'h1F};
    wire [7:0] eff_duty = uart_duty_en ? uart_duty : dip_duty;

    wire [4:0] tri_amp  = tri_phase[5] ? ~tri_phase[4:0] : tri_phase[4:0];
    wire [6:0] tri_sum  = {1'b0, tri_sigma} + {1'b0, tri_amp, 1'b0};

    always @(posedge clk) begin
        if (!rst_n) begin
            pwm_cnt     <= 8'd0;
            tri_phase   <= 6'd0;
            tri_sigma   <= 6'd0;
            tri_dac_out <= 1'b0;
        end else begin
            if (pwm_tick) begin
                pwm_cnt <= pwm_cnt + 8'd1;
                if (pwm_cnt[2:0] == 3'd7) begin
                    tri_phase <= tri_phase + 6'd1;
                end
            end
            // 1st-order 1-bit Delta-Sigma DAC runs at full clk for clean RC filtering
            tri_sigma   <= tri_sum[5:0];
            tri_dac_out <= tri_sum[6];
        end
    end

    wire pwm_out  = (uart_duty_en && (eff_duty == 8'h00)) ? 1'b0 : (pwm_cnt <= eff_duty);
    wire pwm_inv  = ~pwm_out;
    wire clk_div2 = ~pwm_cnt[7];

    // -------------------------------------------------------------------------
    // 4. Mode 1: Glitch-Catching Logic Probe (UART TX) + Hardware Debouncer
    // -------------------------------------------------------------------------
    reg       latched_high;
    reg       latched_low;
    reg       latched_pulse;
    reg       probe_pulse_tx_req;
    reg [3:0] deb_cnt;
    reg       probe_debounced;
    reg       param2_prev;

    wire probe_clear     = ((mode == 2'b01) & param[0]) | uart_cmd_clear;
    wire probe_edge_only = param[1];
    wire probe_pulse_ev  = probe_edge_only ? probe_rising : (probe_rising | probe_falling);
    wire probe_manual_tx = (mode == 2'b01) & param[2] & ~param2_prev;

    always @(posedge clk) begin
        if (!rst_n) begin
            latched_high       <= 1'b0;
            latched_low        <= 1'b0;
            latched_pulse      <= 1'b0;
            probe_pulse_tx_req <= 1'b0;
            deb_cnt            <= 4'd0;
            probe_debounced    <= 1'b0;
            param2_prev        <= 1'b0;
        end else begin
            param2_prev        <= param[2];
            probe_pulse_tx_req <= 1'b0;

            // Hardware debouncer (requires 16 consecutive identical samples)
            if (probe_sync2 == probe_debounced) begin
                deb_cnt <= 4'd0;
            end else if (deb_cnt == 4'hF) begin
                probe_debounced <= probe_sync2;
                deb_cnt         <= 4'd0;
            end else begin
                deb_cnt <= deb_cnt + 4'd1;
            end

            // Logic probe latches
            if (probe_clear) begin
                latched_high  <= 1'b0;
                latched_low   <= 1'b0;
                latched_pulse <= 1'b0;
            end else if (mode == 2'b01) begin
                if (probe_sync2)
                    latched_high <= 1'b1;
                else
                    latched_low  <= 1'b1;

                if (probe_pulse_ev) begin
                    if (!latched_pulse) begin
                        probe_pulse_tx_req <= 1'b1; // Auto-send UART report on first glitch
                    end
                    latched_pulse <= 1'b1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 5. Mode 2: 16-bit Frequency / Rising-Edge Counter
    // -------------------------------------------------------------------------
    reg [15:0] freq_cnt;
    reg        freq_ovf_cur;
    reg [15:0] freq_latched;
    reg        freq_ovf_latched;
    reg        freq_tx_req;

    wire [1:0] freq_nib_sel = param[1:0];
    wire       freq_hold    = (mode == 2'b10) & param[2];
    wire       freq_clear   = uart_cmd_clear;

    wire [15:0] freq_next_cnt = freq_cnt + {15'd0, probe_rising};
    wire        freq_next_ovf = freq_ovf_cur | (probe_rising & (freq_cnt == 16'hFFFF));

    always @(posedge clk) begin
        if (!rst_n || freq_clear) begin
            freq_cnt         <= 16'd0;
            freq_ovf_cur     <= 1'b0;
            freq_latched     <= 16'd0;
            freq_ovf_latched <= 1'b0;
            freq_tx_req      <= 1'b0;
        end else begin
            freq_tx_req <= 1'b0;
            if (gate_tick) begin
                if (!freq_hold) begin
                    freq_latched     <= freq_next_ovf ? 16'hFFFF : freq_next_cnt;
                    freq_ovf_latched <= freq_next_ovf;
                    if (mode == 2'b10) begin
                        freq_tx_req <= 1'b1; // Auto-stream reading over UART_TX
                    end
                end
                freq_cnt     <= 16'd0;
                freq_ovf_cur <= 1'b0;
            end else if (probe_rising) begin
                if (freq_cnt == 16'hFFFF) begin
                    freq_ovf_cur <= 1'b1;
                end else begin
                    freq_cnt <= freq_cnt + 16'd1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 6. Mode 3: Digital Sound Synthesizer & Pattern Generator
    //    param[1:0] selects voice:
    //      2'b00 : C-major chiptune square-wave scale (C5..C6 @ 10 MHz)
    //      2'b01 : 1-bit Delta-Sigma Triangle Synth
    //      2'b10 : 8-bit Maximal-Length LFSR Retro Noise
    //      2'b11 : Frequency Sweep Siren
    //    param[2] : Mute / Pause
    // -------------------------------------------------------------------------
    wire [1:0] audio_voice = param[1:0];
    wire       audio_mute  = (mode == 2'b11) & param[2];
    wire       audio_base_tick = (prescale_cnt[3:0] == 4'hF); // 625 kHz @ 10 MHz

    reg [5:0]  step_cnt;
    reg [9:0]  tone_cnt;
    reg        tone_sq;
    reg [7:0]  lfsr_reg;
    reg [4:0]  synth_phase;
    reg [4:0]  synth_sigma;
    reg        synth_dac;

    wire lfsr_fb = lfsr_reg[7] ^ lfsr_reg[5] ^ lfsr_reg[4] ^ lfsr_reg[3];

    // Note period lookup (half-period in 625 kHz ticks for C5..C6)
    reg [9:0] note_period;
    always @(*) begin
        case (step_cnt[2:0])
            3'd0:    note_period = 10'd597; // C5 (523 Hz)
            3'd1:    note_period = 10'd532; // D5 (587 Hz)
            3'd2:    note_period = 10'd474; // E5 (659 Hz)
            3'd3:    note_period = 10'd447; // F5 (698 Hz)
            3'd4:    note_period = 10'd399; // G5 (784 Hz)
            3'd5:    note_period = 10'd355; // A5 (880 Hz)
            3'd6:    note_period = 10'd316; // B5 (988 Hz)
            default: note_period = 10'd299; // C6 (1047 Hz)
        endcase
    end

    // Siren sweep period (triangle sweep up and down)
    wire [4:0] sweep_pos    = step_cnt[5] ? ~step_cnt[4:0] : step_cnt[4:0];
    wire [9:0] siren_period = 10'd256 + {sweep_pos, 4'b0000};

    wire [9:0] active_period = (audio_voice == 2'b11) ? siren_period :
                               (audio_voice == 2'b01) ? {3'd0, note_period[9:3]} :
                               note_period;

    wire [3:0] synth_amp = synth_phase[4] ? ~synth_phase[3:0] : synth_phase[3:0];
    wire [5:0] synth_sum = {1'b0, synth_sigma} + {1'b0, synth_amp, 1'b0};

    always @(posedge clk) begin
        if (!rst_n) begin
            step_cnt    <= 6'd0;
            tone_cnt    <= 10'd0;
            tone_sq     <= 1'b0;
            lfsr_reg    <= 8'hA5;
            synth_phase <= 5'd0;
            synth_sigma <= 5'd0;
            synth_dac   <= 1'b0;
        end else begin
            if (tempo_tick && !audio_mute) begin
                step_cnt <= step_cnt + 6'd1;
            end

            if (audio_base_tick && !audio_mute) begin
                if (tone_cnt >= active_period) begin
                    tone_cnt    <= 10'd0;
                    tone_sq     <= ~tone_sq;
                    lfsr_reg    <= {lfsr_reg[6:0], lfsr_fb};
                    synth_phase <= synth_phase + 5'd1;
                end else begin
                    tone_cnt <= tone_cnt + 10'd1;
                end
            end

            synth_sigma <= synth_sum[4:0];
            synth_dac   <= synth_sum[5];
        end
    end

    reg audio_raw;
    always @(*) begin
        case (audio_voice)
            2'b00:   audio_raw = tone_sq;
            2'b01:   audio_raw = synth_dac;
            2'b10:   audio_raw = lfsr_reg[0];
            default: audio_raw = tone_sq;
        endcase
    end
    wire audio_out = audio_mute ? 1'b0 : audio_raw;

    // -------------------------------------------------------------------------
    // 7. UART RX (115200 8N1 @ 10 MHz) + Command Parser
    // -------------------------------------------------------------------------
    reg       rx_busy;
    reg [6:0] rx_baud;
    reg [3:0] rx_bit;
    reg [7:0] rx_shift;
    reg [1:0] rx_cmd_state;

    localparam [1:0] CMD_IDLE = 2'd0;
    localparam [1:0] CMD_DUTY = 2'd1;
    localparam [1:0] CMD_MODE = 2'd2;

    always @(posedge clk) begin
        if (!rst_n) begin
            rx_busy        <= 1'b0;
            rx_baud        <= 7'd0;
            rx_bit         <= 4'd0;
            rx_shift       <= 8'd0;
            rx_cmd_state   <= CMD_IDLE;
            uart_mode      <= 2'd0;
            uart_mode_en   <= 1'b0;
            uart_duty      <= 8'h7F;
            uart_duty_en   <= 1'b0;
            uart_cmd_query <= 1'b0;
            uart_cmd_clear <= 1'b0;
        end else begin
            uart_cmd_query <= 1'b0;
            uart_cmd_clear <= 1'b0;

            if (!rx_busy) begin
                if (!rx_sync2) begin
                    // Start bit falling edge detected
                    rx_busy <= 1'b1;
                    rx_baud <= BAUD_HALF;
                    rx_bit  <= 4'd0;
                end
            end else if (rx_baud != 7'd0) begin
                rx_baud <= rx_baud - 7'd1;
            end else begin
                rx_baud <= BAUD_MAX;
                if (rx_bit == 4'd0) begin
                    // Verify start bit still low at mid-bit
                    if (rx_sync2) begin
                        rx_busy <= 1'b0; // False start glitch
                    end else begin
                        rx_bit <= 4'd1;
                    end
                end else if (rx_bit <= 4'd8) begin
                    rx_shift <= {rx_sync2, rx_shift[7:1]};
                    rx_bit   <= rx_bit + 4'd1;
                end else begin
                    // Stop bit reached: process received byte rx_shift
                    rx_busy <= 1'b0;
                    if (rx_sync2) begin
                        case (rx_cmd_state)
                            CMD_DUTY: begin
                                uart_duty    <= rx_shift;
                                uart_duty_en <= 1'b1;
                                rx_cmd_state <= CMD_IDLE;
                            end
                            CMD_MODE: begin
                                if (rx_shift >= 8'h30 && rx_shift <= 8'h33) begin
                                    uart_mode    <= rx_shift[1:0];
                                    uart_mode_en <= 1'b1;
                                end else if (rx_shift == 8'h34) begin
                                    uart_mode_en <= 1'b0;
                                end
                                rx_cmd_state <= CMD_IDLE;
                            end
                            default: begin
                                case (rx_shift)
                                    8'h3F: uart_cmd_query <= 1'b1; // '?'
                                    8'h43: uart_cmd_clear <= 1'b1; // 'C'
                                    8'h52: uart_duty_en   <= 1'b0; // 'R'
                                    8'h44: rx_cmd_state   <= CMD_DUTY; // 'D'
                                    8'h4D: rx_cmd_state   <= CMD_MODE; // 'M'
                                    default: ;
                                endcase
                            end
                        endcase
                    end
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 8. UART TX (115200 8N1 @ 10 MHz) + 6-Byte ASCII Frame Sequencer
    //    Transmits:
    //      Mode 01 (Probe): "P:H\r\n" / "P:L\r\n" / "S:H\r\n" / "S:L\r\n" (5 bytes)
    //      Modes 00/10/11 : "<4-hex-digits>\r\n" (6 bytes)
    // -------------------------------------------------------------------------
    function [7:0] hex_to_ascii;
        input [3:0] nib;
        begin
            hex_to_ascii = (nib < 4'd10) ? (8'h30 + {4'd0, nib}) : (8'h37 + {4'd0, nib});
        end
    endfunction

    reg        tx_msg_active;
    reg [2:0]  tx_msg_idx;
    reg        tx_msg_is_probe;
    reg [15:0] tx_msg_val;
    reg        tx_probe_pulse;
    reg        tx_probe_level;

    reg        tx_busy;
    reg [6:0]  tx_baud;
    reg [3:0]  tx_bit;
    reg [9:0]  tx_shift;

    wire tx_trigger = uart_cmd_query | probe_pulse_tx_req | probe_manual_tx | freq_tx_req;

    wire [15:0] cur_status_val =
        (mode == 2'b00) ? {8'h00, eff_duty} :
        (mode == 2'b10) ? freq_latched :
        {2'b00, step_cnt, lfsr_reg};

    // Next byte to send in current ASCII message
    reg [7:0] tx_next_byte;
    reg       tx_last_byte;
    always @(*) begin
        if (tx_msg_is_probe) begin
            tx_last_byte = (tx_msg_idx == 3'd4);
            case (tx_msg_idx)
                3'd0:    tx_next_byte = tx_probe_pulse ? 8'h50 : 8'h53; // 'P' or 'S'
                3'd1:    tx_next_byte = 8'h3A;                          // ':'
                3'd2:    tx_next_byte = tx_probe_level ? 8'h48 : 8'h4C; // 'H' or 'L'
                3'd3:    tx_next_byte = 8'h0D;                          // '\r'
                default: tx_next_byte = 8'h0A;                          // '\n'
            endcase
        end else begin
            tx_last_byte = (tx_msg_idx == 3'd5);
            case (tx_msg_idx)
                3'd0:    tx_next_byte = hex_to_ascii(tx_msg_val[15:12]);
                3'd1:    tx_next_byte = hex_to_ascii(tx_msg_val[11:8]);
                3'd2:    tx_next_byte = hex_to_ascii(tx_msg_val[7:4]);
                3'd3:    tx_next_byte = hex_to_ascii(tx_msg_val[3:0]);
                3'd4:    tx_next_byte = 8'h0D;                          // '\r'
                default: tx_next_byte = 8'h0A;                          // '\n'
            endcase
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            tx_msg_active   <= 1'b0;
            tx_msg_idx      <= 3'd0;
            tx_msg_is_probe <= 1'b0;
            tx_msg_val      <= 16'd0;
            tx_probe_pulse  <= 1'b0;
            tx_probe_level  <= 1'b0;
            tx_busy         <= 1'b0;
            tx_baud         <= 7'd0;
            tx_bit          <= 4'd0;
            tx_shift        <= 10'h3FF;
        end else begin
            // Start a new message if idle
            if (!tx_msg_active && !tx_busy && tx_trigger) begin
                tx_msg_active   <= 1'b1;
                tx_msg_idx      <= 3'd0;
                tx_msg_is_probe <= (mode == 2'b01);
                tx_msg_val      <= cur_status_val;
                tx_probe_pulse  <= latched_pulse | probe_pulse_tx_req;
                tx_probe_level  <= probe_sync2;
            end

            // UART byte shifter
            if (tx_busy) begin
                if (tx_baud != 7'd0) begin
                    tx_baud <= tx_baud - 7'd1;
                end else begin
                    tx_baud  <= BAUD_MAX;
                    tx_shift <= {1'b1, tx_shift[9:1]};
                    if (tx_bit == 4'd9) begin
                        tx_busy <= 1'b0;
                    end else begin
                        tx_bit <= tx_bit + 4'd1;
                    end
                end
            end else if (tx_msg_active) begin
                // Load next byte into UART shifter
                tx_shift <= {1'b1, tx_next_byte, 1'b0}; // stop(1), data[7:0], start(0)
                tx_busy  <= 1'b1;
                tx_baud  <= BAUD_MAX;
                tx_bit   <= 4'd0;
                if (tx_last_byte) begin
                    tx_msg_active <= 1'b0;
                end else begin
                    tx_msg_idx <= tx_msg_idx + 3'd1;
                end
            end
        end
    end

    wire uart_tx_pin = tx_busy ? tx_shift[0] : 1'b1;

    // -------------------------------------------------------------------------
    // 9. 7-Segment Display Decoder (uo_out[6:0] = {G,F,E,D,C,B,A}, active-high)
    // -------------------------------------------------------------------------
    reg [3:0] freq_nib;
    always @(*) begin
        case (freq_nib_sel)
            2'd0:    freq_nib = freq_latched[3:0];
            2'd1:    freq_nib = freq_latched[7:4];
            2'd2:    freq_nib = freq_latched[11:8];
            default: freq_nib = freq_latched[15:12];
        endcase
    end

    reg [3:0] hex_digit;
    always @(*) begin
        case (mode)
            2'b00:   hex_digit = uart_duty_en ? eff_duty[7:4] : ({1'b0, param} + 4'd1);
            2'b01:   hex_digit = 4'd1; // Probe details go out over UART_TX
            2'b10:   hex_digit = freq_nib;
            default: hex_digit = step_cnt[3:0];
        endcase
    end

    reg [6:0] hex_seg;
    always @(*) begin
        case (hex_digit)
            4'h0:    hex_seg = 7'b011_1111;
            4'h1:    hex_seg = 7'b000_0110;
            4'h2:    hex_seg = 7'b101_1011;
            4'h3:    hex_seg = 7'b100_1111;
            4'h4:    hex_seg = 7'b110_0110;
            4'h5:    hex_seg = 7'b110_1101;
            4'h6:    hex_seg = 7'b111_1101;
            4'h7:    hex_seg = 7'b000_0111;
            4'h8:    hex_seg = 7'b111_1111;
            4'h9:    hex_seg = 7'b110_1111;
            4'hA:    hex_seg = 7'b111_0111;
            4'hB:    hex_seg = 7'b111_1100;
            4'hC:    hex_seg = 7'b011_1001;
            4'hD:    hex_seg = 7'b101_1110;
            4'hE:    hex_seg = 7'b111_1001;
            default: hex_seg = 7'b111_0001; // 4'hF
        endcase
    end

    reg       dp_out;
    reg [4:0] uio_hi;
    always @(*) begin
        case (mode)
            2'b00: begin
                dp_out = pwm_out;
                uio_hi = {pwm_cnt[7], tri_dac_out, clk_div2, pwm_inv, pwm_out};
            end
            2'b01: begin
                dp_out = probe_sync2;
                uio_hi = {probe_sync2, latched_low, latched_high, latched_pulse, probe_debounced};
            end
            2'b10: begin
                dp_out = freq_ovf_latched;
                uio_hi = {freq_latched[1:0], probe_sync2, freq_ovf_latched, gate_tick};
            end
            default: begin
                dp_out = audio_out;
                uio_hi = {step_cnt[1:0], lfsr_reg[0], tone_sq, audio_out};
            end
        endcase
    end

    assign uo_out  = {dp_out, hex_seg};
    assign uio_out = {uio_hi, uart_tx_pin, 2'b00}; // uio[2]=UART_TX, uio[1:0]=inputs

endmodule
