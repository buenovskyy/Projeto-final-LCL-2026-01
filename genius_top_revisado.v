module genius_top (
    input             CLOCK_50,
    input      [17:0] SW,
    input      [3:0]  KEY,
    output     [17:0] LEDR,
    output     [7:0]  LEDG,
    output     [6:0]  HEX0, HEX1, HEX2, HEX3,
    output     [6:0]  HEX4, HEX5, HEX6, HEX7,
    inout      [35:0] GPIO_0
);

    //controles
    wire power    = SW[0];
    wire start    = SW[2];
    wire reset_sw = SW[1];

    //tempo
    wire tick;
    fdiv u_fdiv (.clkin(CLOCK_50), .clkout(tick));

    //debounce cores e reset
    wire [3:0] color_clean;
    wire [3:0] color_pulse;
    wire       rst_clean;
    wire       rst_pulse;
    genvar gi;
    generate
        for (gi = 0; gi < 4; gi = gi + 1) begin : DB_COLOR
            debounce #(.N(20)) db_c (
                .clk   (CLOCK_50),
                .noisy (~KEY[gi]),
                .clean (color_clean[gi]),
                .pulse (color_pulse[gi])
            );
        end
    endgenerate

    debounce #(.N(20)) db_rst (
        .clk   (CLOCK_50),
        .noisy (reset_sw),
        .clean (rst_clean),
        .pulse (rst_pulse)
    );

    //gerador pseudoaleatorio
    wire [15:0] rnd;
    lfsr #(.SEED(16'hACE1)) u_lfsr (
        .clk   (CLOCK_50),
        .en    (1'b1),
        .value (rnd)
    );

    //memoria
    reg [1:0]  seq [0:30];
    reg [5:0]  seq_len;
    reg [5:0]  show_idx;
    reg [5:0]  play_idx;
    reg [1:0]  pressed;

    //placar
    reg [13:0] score;
    reg [13:0] max_score;

    //saidas do jogo
    reg [3:0]  led_color;
    reg        buzz_show;

    //temporizadores
    reg [4:0]  t_tk;       
    reg [4:0]  lose_cnt;   

    //estados
    localparam ST_OFF      = 4'd0;   // desligado
    localparam ST_INIT     = 4'd1;   // ligado, zera tudo, espera Inicio
    localparam ST_NEWCOLOR = 4'd2;   // sorteia e adiciona nova cor
    localparam ST_SHOW     = 4'd3;   // led aceso + bip
    localparam ST_SHOW_GAP = 4'd4;   // intervalo entre LEDs
    localparam ST_WAIT     = 4'd5;   // espera jogador (timeout 5 s)
    localparam ST_CHECK    = 4'd6;   // compara pressao com esperado
    localparam ST_ROUND_OK = 4'd7;   // acertou a sequencia inteira
    localparam ST_LOSE     = 4'd8;   // derrota, pisca + buzzer
    localparam ST_PAUSE    = 4'd9;   // inicio desligado -> pausa

    reg [3:0] state;

    //seguranca de power-up
    initial begin
        state     = ST_OFF;
        seq_len   = 6'd0;
        show_idx  = 6'd0;
        play_idx  = 6'd0;
        pressed   = 2'd0;
        score     = 14'd0;
        max_score = 14'd0;
        led_color = 4'd0;
        buzz_show = 1'b0;
        t_tk      = 5'd0;
        lose_cnt  = 5'd0;
    end

    localparam [4:0] T_ON_TK      = 5'd2;    
    localparam [4:0] T_OFF_TK     = 5'd2;    
    localparam [4:0] T_TIMEOUT_TK = 5'd11;   

    //aux
    function [1:0] enc_color;
        input [3:0] b;
        begin
            casez (b)
                4'b???1: enc_color = 2'd0;
                4'b??10: enc_color = 2'd1;
                4'b?100: enc_color = 2'd2;
                4'b1000: enc_color = 2'd3;
                default: enc_color = 2'd0;
            endcase
        end
    endfunction

    function [3:0] onehot;
        input [1:0] c;
        begin
            onehot = (4'b0001 << c);
        end
    endfunction

    // moore e datapath
    always @(posedge CLOCK_50) begin
        if (!power) begin
            state     <= ST_OFF;
            score     <= 14'd0;
            max_score <= 14'd0;
            seq_len   <= 6'd0;
            led_color <= 4'd0;
            buzz_show <= 1'b0;
            t_tk      <= 5'd0;
            lose_cnt  <= 5'd0;
        end else begin
            if (tick) t_tk <= t_tk + 5'd1;
            buzz_show <= 1'b0;

            if (rst_pulse) begin
                score     <= 14'd0;
                seq_len   <= 6'd0;
                led_color <= 4'd0;
                state     <= ST_INIT;
                t_tk      <= 5'd0;
            end
            else if (!start &&
                     (state == ST_SHOW || state == ST_SHOW_GAP ||
                      state == ST_WAIT || state == ST_CHECK ||
                      state == ST_ROUND_OK || state == ST_NEWCOLOR)) begin
                state     <= ST_PAUSE;
                led_color <= 4'd0;
                t_tk      <= 5'd0;
            end
            else begin
                case (state)

                    ST_OFF: begin
                        state <= ST_INIT;
                        t_tk  <= 5'd0;
                    end

                    ST_INIT: begin
                        led_color <= 4'd0;
                        if (start) begin
                            state <= ST_NEWCOLOR;
                            t_tk  <= 5'd0;
                        end
                    end

                    ST_NEWCOLOR: begin
                        seq[seq_len] <= rnd[1:0];
                        seq_len      <= seq_len + 6'd1;
                        show_idx     <= 6'd0;
                        state        <= ST_SHOW;
                        t_tk         <= 5'd0;
                    end

                    ST_SHOW: begin
                        led_color <= onehot(seq[show_idx]);
                        buzz_show <= 1'b1;
                        if (t_tk >= T_ON_TK) begin
                            led_color <= 4'd0;
                            state     <= ST_SHOW_GAP;
                            t_tk      <= 5'd0;
                        end
                    end

                    ST_SHOW_GAP: begin
                        led_color <= 4'd0;
                        if (t_tk >= T_OFF_TK) begin
                            if (show_idx == seq_len - 6'd1) begin
                                play_idx <= 6'd0;
                                state    <= ST_WAIT;
                                t_tk     <= 5'd0;
                            end else begin
                                show_idx <= show_idx + 6'd1;
                                state    <= ST_SHOW;
                                t_tk     <= 5'd0;
                            end
                        end
                    end

                    ST_WAIT: begin
                        led_color <= color_clean;   // feedback, acende a cor
                        if (|color_pulse) begin
                            pressed <= enc_color(color_pulse);
                            state   <= ST_CHECK;
                            t_tk    <= 5'd0;
                        end else if (t_tk >= T_TIMEOUT_TK) begin
                            // derrota 1, nao pressionou em 5 s
                            if (score > max_score) max_score <= score;
                            state    <= ST_LOSE;
                            t_tk     <= 5'd0;
                            lose_cnt <= 5'd0;
                        end
                    end

                    ST_CHECK: begin
                        led_color <= 4'd0;
                        if (pressed == seq[play_idx]) begin
                            score <= score + 14'd10;
                            if (play_idx == seq_len - 6'd1) begin
                                state <= ST_ROUND_OK;
                                t_tk  <= 5'd0;
                            end else begin
                                play_idx <= play_idx + 6'd1;
                                state    <= ST_WAIT;
                                t_tk     <= 5'd0;
                            end
                        end else begin
                            // derrota 2, errou a sequencia
                            if (score > max_score) max_score <= score;
                            state    <= ST_LOSE;
                            t_tk     <= 5'd0;
                            lose_cnt <= 5'd0;
                        end
                    end

                    ST_ROUND_OK: begin
                        if (seq_len < 6'd31) begin
                            state <= ST_NEWCOLOR;
                            t_tk  <= 5'd0;
                        end else begin
                            show_idx <= 6'd0;
                            state    <= ST_SHOW;
                            t_tk     <= 5'd0;
                        end
                    end

                    ST_LOSE: begin
                        led_color <= 4'd0;
                        // conta ate saturar (nao da a volta como o t_tk)
                        if (tick && lose_cnt != 5'd31)
                            lose_cnt <= lose_cnt + 5'd1;
                        // sai apenas via rst_pulse (tratado acima)
                    end

                    ST_PAUSE: begin
                        led_color <= 4'd0;
                        if (start) begin
                            show_idx <= 6'd0;
                            state    <= ST_SHOW;
                            t_tk     <= 5'd0;
                        end
                    end

                    default: state <= ST_INIT;
                endcase
            end
        end
    end

    //saidas, leds buzzer e displays
    wire flash     = t_tk[0]; 

    // buzzer da derrota: apita 5 vezes e para
    wire buzz_lose = (state == ST_LOSE) & lose_cnt[0] & (lose_cnt < 5'd10);
    wire buzzer_on = buzz_show | buzz_lose;

    assign LEDG = (state == ST_LOSE) ? {8{flash}}  : {4'b0000, led_color};
    assign LEDR = (state == ST_LOSE) ? {18{flash}} : 18'b0;

    wire tone_out;

    assign GPIO_0[0]   = tone_out;
    assign GPIO_0[4:1] = led_color;

    tone_gen #(.HALF(16'd25000)) u_tone (
        .clk (CLOCK_50),
        .en  (buzzer_on),
        .out (tone_out)
    );

    //placar e displays
    wire [13:0] cur_disp = (score > 14'd9999)     ? 14'd9999 : score;
    wire [13:0] max_disp = (max_score > 14'd9999) ? 14'd9999 : max_score;
    wire [15:0] cur_bcd, max_bcd;

    bin2bcd u_bcd_cur (.bin(cur_disp), .bcd(cur_bcd));
    bin2bcd u_bcd_max (.bin(max_disp), .bcd(max_bcd));

    wire blank = (state == ST_OFF);

    hex7seg h0 (.bin(cur_bcd[3:0]),   .blank(blank), .seg(HEX0));
    hex7seg h1 (.bin(cur_bcd[7:4]),   .blank(blank), .seg(HEX1));
    hex7seg h2 (.bin(cur_bcd[11:8]),  .blank(blank), .seg(HEX2));
    hex7seg h3 (.bin(cur_bcd[15:12]), .blank(blank), .seg(HEX3));
    hex7seg h4 (.bin(max_bcd[3:0]),   .blank(blank), .seg(HEX4));
    hex7seg h5 (.bin(max_bcd[7:4]),   .blank(blank), .seg(HEX5));
    hex7seg h6 (.bin(max_bcd[11:8]),  .blank(blank), .seg(HEX6));
    hex7seg h7 (.bin(max_bcd[15:12]), .blank(blank), .seg(HEX7));

endmodule


//freq div
module fdiv (clkin, clkout);
    input  clkin;
    output reg clkout;
    integer cont;
    initial begin
        cont   = 0;
        clkout = 0;
    end

    always @(posedge clkin) begin
        if (cont == 25000000) begin
            cont   <= 0;
            clkout <= 1;
        end else begin
            cont   <= cont + 1;
            clkout <= 0;
        end
    end
endmodule


//debounce
module debounce #(parameter N = 20) (
    input  clk,
    input  noisy,
    output reg clean,
    output reg pulse
);
    reg s0, s1;
    reg [N-1:0] cnt;
    reg clean_d;

    initial begin
        clean = 1'b0; pulse = 1'b0; cnt = {N{1'b0}};
        s0 = 1'b0; s1 = 1'b0; clean_d = 1'b0;
    end

    always @(posedge clk) begin
        s0 <= noisy;
        s1 <= s0;
        if (s1 == clean)
            cnt <= {N{1'b0}};
        else begin
            cnt <= cnt + 1'b1;
            if (&cnt) clean <= s1;
        end
        clean_d <= clean;
        pulse   <= clean & ~clean_d;
    end
endmodule

//lfsr 16bits
module lfsr #(parameter [15:0] SEED = 16'hACE1) (
    input  clk,
    input  en,
    output reg [15:0] value
);
    wire fb = value[15] ^ value[14] ^ value[12] ^ value[10];

    initial value = SEED;

    always @(posedge clk) begin
        if (value == 16'd0)
            value <= SEED;
        else if (en)
            value <= {value[14:0], fb};
    end
endmodule


module tone_gen #(parameter [15:0] HALF = 16'd25000) (
    input  clk,
    input  en,
    output reg out
);
    reg [15:0] cnt;
    initial begin out = 1'b0; cnt = 16'd0; end

    always @(posedge clk) begin
        if (!en) begin
            cnt <= 16'd0;
            out <= 1'b0;
        end else if (cnt >= HALF) begin
            cnt <= 16'd0;
            out <= ~out;
        end else begin
            cnt <= cnt + 16'd1;
        end
    end
endmodule


//binario
module bin2bcd (
    input  [13:0] bin,
    output reg [15:0] bcd
);
    integer i;
    always @(*) begin
        bcd = 16'd0;
        for (i = 13; i >= 0; i = i - 1) begin
            if (bcd[3:0]   >= 4'd5) bcd[3:0]   = bcd[3:0]   + 4'd3;
            if (bcd[7:4]   >= 4'd5) bcd[7:4]   = bcd[7:4]   + 4'd3;
            if (bcd[11:8]  >= 4'd5) bcd[11:8]  = bcd[11:8]  + 4'd3;
            if (bcd[15:12] >= 4'd5) bcd[15:12] = bcd[15:12] + 4'd3;
            bcd = {bcd[14:0], bin[i]};
        end
    end
endmodule


//decoder de 7 segmentos
module hex7seg (
    input  [3:0] bin,
    input        blank,
    output reg [6:0] seg
);
    always @(*) begin
        if (blank)
            seg = 7'h7F;
        else case (bin)
            4'h0: seg = 7'b1000000;
            4'h1: seg = 7'b1111001;
            4'h2: seg = 7'b0100100;
            4'h3: seg = 7'b0110000;
            4'h4: seg = 7'b0011001;
            4'h5: seg = 7'b0010010;
            4'h6: seg = 7'b0000010;
            4'h7: seg = 7'b1111000;
            4'h8: seg = 7'b0000000;
            4'h9: seg = 7'b0010000;
            default: seg = 7'h7F;
        endcase
    end
endmodule
