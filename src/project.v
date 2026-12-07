/*
 * Copyright (c) 2026 Victorius Deo Andila Dharmawan
 * SPDX-License-Identifier: Apache-2.0
 *
 * Pocket EE Bench Multi-Tool (Tiny Tapeout GF180 1x1)
 *
 * Modes (selected via ui_in[1:0]):
 *   2'b00 : Programmable PWM / Clock Generator
 *   2'b01 : Glitch-Catching Logic Probe (input on uio_in[0])
 *   2'b10 : Frequency / Edge Counter    (input on uio_in[0])
 *   2'b11 : Digital Test Pattern Generator (Counter, Walking-1, AA/55, LFSR PRBS)
 */

`default_nettype none

module tt_um_vicdeo_ee_multitool (
    input  wire [7:0] ui_in,    // Dedicated inputs (DIP switches)
    output wire [7:0] uo_out,   // Dedicated outputs (7-segment display + DP)
    input  wire [7:0] uio_in,   // IOs: Input path  (uio_in[0] = external probe)
    output wire [7:0] uio_out,  // IOs: Output path (uio_out[7:1] = bench outputs)
    output wire [7:0] uio_oe,   // IOs: Enable path (0=input, 1=output)
    input  wire       ena,      // Always 1 when the design is powered
    input  wire       clk,      // System clock (nominal 10 MHz)
    input  wire       rst_n     // Active-low synchronous reset
);

    // -------------------------------------------------------------------------
    // Fixed IO direction: uio[0] is ALWAYS input (probe_in) to avoid contention
    // uio[7:1] are ALWAYS outputs.
    // -------------------------------------------------------------------------
    assign uio_oe = 8'b1111_1110;

    // Silence unused-signal linter warnings
    wire _unused = &{ena, uio_in[7:1], 1'b0};

    // Control fields from DIP switches
    wire [1:0] mode    = ui_in[1:0];
    wire [2:0] rate    = ui_in[4:2];
    wire [2:0] param   = ui_in[7:5];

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

    // Single-cycle step tick for PWM (Mode 0) and Pattern Gen (Mode 3)
    reg step_tick;
    always @(*) begin
        case (rate)
            3'd0:    step_tick = 1'b1;                             // div 1
            3'd1:    step_tick = (prescale_cnt[1:0]   == 2'h3);    // div 4
            3'd2:    step_tick = (prescale_cnt[3:0]   == 4'hF);    // div 16
            3'd3:    step_tick = (prescale_cnt[5:0]   == 6'h3F);   // div 64
            3'd4:    step_tick = (prescale_cnt[7:0]   == 8'hFF);   // div 256
            3'd5:    step_tick = (prescale_cnt[11:0]  == 12'hFFF); // div 4096
            3'd6:    step_tick = (prescale_cnt[15:0]  == 16'hFFFF);// div 65536
            default: step_tick = (prescale_cnt[19:0]  == 20'hFFFFF);// div 1048576
        endcase
    end

    // Single-cycle gate window tick for Frequency Counter (Mode 2)
    reg gate_tick;
    always @(*) begin
        case (rate)
            3'd0:    gate_tick = (prescale_cnt[5:0]   == 6'h3F);    // 64 cycles
            3'd1:    gate_tick = (prescale_cnt[7:0]   == 8'hFF);    // 256 cycles
            3'd2:    gate_tick = (prescale_cnt[9:0]   == 10'h3FF);  // 1024 cycles
            3'd3:    gate_tick = (prescale_cnt[11:0]  == 12'hFFF);  // 4096 cycles
            3'd4:    gate_tick = (prescale_cnt[13:0]  == 14'h3FFF); // 16384 cycles
            3'd5:    gate_tick = (prescale_cnt[15:0]  == 16'hFFFF); // 65536 cycles
            3'd6:    gate_tick = (prescale_cnt[19:0]  == 20'hFFFFF);// 1048576 cycles (~0.105s @10MHz)
            default: gate_tick = (prescale_cnt[22:0]  == 23'h7FFFFF);// 8388608 cycles (~0.839s @10MHz)
        endcase
    end

    // -------------------------------------------------------------------------
    // 2. External Probe Input Synchronizer (uio_in[0])
    // -------------------------------------------------------------------------
    reg probe_sync1;
    reg probe_sync2;
    reg probe_prev;

    always @(posedge clk) begin
        if (!rst_n) begin
            probe_sync1 <= 1'b0;
            probe_sync2 <= 1'b0;
            probe_prev  <= 1'b0;
        end else begin
            probe_sync1 <= uio_in[0];
            probe_sync2 <= probe_sync1;
            probe_prev  <= probe_sync2;
        end
    end

    wire probe_rising  =  probe_sync2 & ~probe_prev;
    wire probe_falling = ~probe_sync2 &  probe_prev;

    // -------------------------------------------------------------------------
    // 3. Mode 0: Programmable 8-Step PWM & Clock Divider
    //    param[2:0] sets duty cycle from 1/8 (12.5%) up to 8/8 (100%).
    //    param = 3'd3 gives an exact 50% square wave.
    // -------------------------------------------------------------------------
    reg [2:0] pwm_cnt;

    always @(posedge clk) begin
        if (!rst_n) begin
            pwm_cnt <= 3'd0;
        end else if (step_tick) begin
            pwm_cnt <= pwm_cnt + 3'd1;
        end
    end

    wire pwm_out  = (pwm_cnt <= param);
    wire pwm_inv  = ~pwm_out;
    wire clk_div2 = ~pwm_cnt[2]; // 50% duty square wave at PWM frequency

    // -------------------------------------------------------------------------
    // 4. Mode 1: Glitch-Catching Logic Probe
    //    param[0] (ui_in[5]): clear latches
    //    param[1] (ui_in[6]): edge_mode (0=both edges, 1=rising edge only)
    //    param[2] (ui_in[7]): hold (freeze latched state)
    // -------------------------------------------------------------------------
    reg latched_high;
    reg latched_low;
    reg latched_pulse;

    wire probe_clear     = (mode == 2'b01) & param[0];
    wire probe_edge_only = param[1];
    wire probe_hold      = (mode == 2'b01) & param[2];
    wire probe_pulse_ev  = probe_edge_only ? probe_rising : (probe_rising | probe_falling);

    always @(posedge clk) begin
        if (!rst_n || probe_clear) begin
            latched_high  <= 1'b0;
            latched_low   <= 1'b0;
            latched_pulse <= 1'b0;
        end else if ((mode == 2'b01) && !probe_hold) begin
            if (probe_sync2)
                latched_high <= 1'b1;
            else
                latched_low  <= 1'b1;

            if (probe_pulse_ev)
                latched_pulse <= 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // 5. Mode 2: Frequency / Rising-Edge Counter
    //    param[0] (ui_in[5]): nibble_sel (0=low nibble, 1=high nibble on 7-seg)
    //    param[1] (ui_in[6]): clear counter & overflow
    //    param[2] (ui_in[7]): hold latched reading
    // -------------------------------------------------------------------------
    reg [7:0] freq_cnt;
    reg       freq_ovf_cur;
    reg [7:0] freq_latched;
    reg       freq_ovf_latched;

    wire freq_nibble_sel = param[0];
    wire freq_clear      = (mode == 2'b10) & param[1];
    wire freq_hold       = (mode == 2'b10) & param[2];

    wire [7:0] freq_next_cnt = freq_cnt + {7'd0, probe_rising};
    wire       freq_next_ovf = freq_ovf_cur | (probe_rising & (freq_cnt == 8'hFF));

    always @(posedge clk) begin
        if (!rst_n || freq_clear) begin
            freq_cnt         <= 8'd0;
            freq_ovf_cur     <= 1'b0;
            freq_latched     <= 8'd0;
            freq_ovf_latched <= 1'b0;
        end else if (gate_tick) begin
            if (!freq_hold) begin
                freq_latched     <= freq_next_ovf ? 8'hFF : freq_next_cnt;
                freq_ovf_latched <= freq_next_ovf;
            end
            freq_cnt     <= 8'd0;
            freq_ovf_cur <= 1'b0;
        end else if (probe_rising) begin
            if (freq_cnt == 8'hFF) begin
                freq_ovf_cur <= 1'b1;
            end else begin
                freq_cnt <= freq_cnt + 8'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 6. Mode 3: Digital Test Pattern Generator
    //    param[1:0] (ui_in[6:5]): pattern select
    //      2'b00 : Binary up-counter
    //      2'b01 : Walking-1 ring counter
    //      2'b10 : Alternating checkerboard (1010101 / 0101010)
    //      2'b11 : 8-bit maximal-length LFSR PRBS
    //    param[2]   (ui_in[7]): pause
    // -------------------------------------------------------------------------
    reg [6:0] pat_cnt;
    reg [6:0] walk_reg;
    reg [7:0] lfsr_reg;
    reg       pat_heartbeat;

    wire [1:0] pat_sel   = param[1:0];
    wire       pat_pause = (mode == 2'b11) & param[2];
    wire       lfsr_fb   = lfsr_reg[7] ^ lfsr_reg[5] ^ lfsr_reg[4] ^ lfsr_reg[3];

    always @(posedge clk) begin
        if (!rst_n) begin
            pat_cnt       <= 7'd0;
            walk_reg      <= 7'b000_0001;
            lfsr_reg      <= 8'hA5;
            pat_heartbeat <= 1'b0;
        end else if (step_tick && !pat_pause) begin
            pat_cnt       <= pat_cnt + 7'd1;
            walk_reg      <= {walk_reg[5:0], walk_reg[6]};
            lfsr_reg      <= {lfsr_reg[6:0], lfsr_fb};
            pat_heartbeat <= ~pat_heartbeat;
        end
    end

    reg [6:0] pat_out;
    always @(*) begin
        case (pat_sel)
            2'b00:   pat_out = pat_cnt;
            2'b01:   pat_out = walk_reg;
            2'b10:   pat_out = pat_cnt[0] ? 7'b101_0101 : 7'b010_1010;
            default: pat_out = lfsr_reg[6:0];
        endcase
    end

    // -------------------------------------------------------------------------
    // 7. 7-Segment Display Decoder (uo_out[6:0] = {G,F,E,D,C,B,A}, active-high)
    // -------------------------------------------------------------------------
    reg [3:0] hex_digit;
    always @(*) begin
        case (mode)
            2'b00:   hex_digit = {1'b0, param} + 4'd1; // Displays 1..8 (duty n/8)
            2'b10:   hex_digit = freq_nibble_sel ? freq_latched[7:4] : freq_latched[3:0];
            2'b11:   hex_digit = pat_out[3:0];
            default: hex_digit = 4'd0;
        endcase
    end

    reg [6:0] hex_seg;
    always @(*) begin
        case (hex_digit)
            4'h0: hex_seg = 7'b011_1111;
            4'h1: hex_seg = 7'b000_0110;
            4'h2: hex_seg = 7'b101_1011;
            4'h3: hex_seg = 7'b100_1111;
            4'h4: hex_seg = 7'b110_0110;
            4'h5: hex_seg = 7'b110_1101;
            4'h6: hex_seg = 7'b111_1101;
            4'h7: hex_seg = 7'b000_0111;
            4'h8: hex_seg = 7'b111_1111;
            4'h9: hex_seg = 7'b110_1111;
            4'hA: hex_seg = 7'b111_0111;
            4'hB: hex_seg = 7'b111_1100;
            4'hC: hex_seg = 7'b011_1001;
            4'hD: hex_seg = 7'b101_1110;
            4'hE:    hex_seg = 7'b111_1001;
            default: hex_seg = 7'b111_0001; // 4'hF
        endcase
    end

    // Logic probe characters: 'P' (pulse), 'H' (high), 'L' (low)
    localparam [6:0] SEG_P = 7'b111_0011;
    localparam [6:0] SEG_H = 7'b111_0110;
    localparam [6:0] SEG_L = 7'b011_1000;

    wire [6:0] probe_seg = latched_pulse ? SEG_P : (probe_sync2 ? SEG_H : SEG_L);

    // Output muxes
    reg [7:0] uo_mux;
    reg [6:0] uio_mux;

    always @(*) begin
        case (mode)
            2'b00: begin
                uo_mux  = {pwm_out, hex_seg};
                uio_mux = {pwm_cnt[2:0], prescale_cnt[3], clk_div2, pwm_inv, pwm_out};
            end
            2'b01: begin
                uo_mux  = {probe_sync2, probe_seg};
                uio_mux = {probe_falling, probe_rising, probe_sync2, probe_pulse_ev,
                           latched_low, latched_high, latched_pulse};
            end
            2'b10: begin
                uo_mux  = {freq_ovf_latched, hex_seg};
                uio_mux = {freq_latched[3:0], probe_sync2, freq_ovf_latched, gate_tick};
            end
            default: begin
                uo_mux  = {pat_heartbeat, hex_seg};
                uio_mux = pat_out;
            end
        endcase
    end

    assign uo_out  = uo_mux;
    assign uio_out = {uio_mux, 1'b0}; // uio[0] is input (uio_oe[0] == 0)

endmodule
