//
// Save states for the Gauntlet core.
//
// The Pocket creates a save state with host command 00A0 and loads one with
// 00A4 (core_bridge_cmd.v). The state is staged in PSRAM die 0 from word 0,
// and the Pocket reads or writes it there over the bridge at 0x40000000.
//
// Saving: stop the game clocks, copy the game state from the save state bus
// into PSRAM behind a header, start the game clocks.
// Loading: check the header the Pocket wrote, stop the game clocks, copy
// PSRAM back over the save state bus, start the game clocks.
//
// Blob layout, in file byte order:
//   0  "GNTS"
//   4  format version, 16-bit little endian
//   6  game id (core_top GAME_ID_*), 16-bit little endian
//   8  blob length in bytes, 32-bit little endian
//   12 zero
//   16 save state bus bytes 0000 to BFFF, in address order
//
// Format version 1: game RAMs and EEPROM only.
//

`default_nettype none

package ss_pkg;
    localparam [15:0] SS_VERSION  = 16'd1;
    localparam [15:0] HDR_WORDS   = 16'd8;
    localparam [15:0] SS_WORDS    = 16'h6000;     // save state bus bytes 0000-BFFF
    localparam [31:0] BLOB_BYTES  = {15'h0, HDR_WORDS + SS_WORDS, 1'b0};
    localparam [31:0] BLOB_ADDR   = 32'h40000000;
endpackage


//
// Stops and starts the game clocks on clk_14.
//
// The PLL places the clk_14 rising edges halfway between clk_7 edges, and the
// falling edges of both clocks together at each clk_7 falling edge
// (mf_pllbase: clk_14 at 180 degrees, clk_7 at 180 degrees). Each clock gate
// registers its enable on the falling edge of its clock. run changes only on
// the clk_14 rising edge in the high half of clk_7, so both gates take the new
// value at the same clk_7 falling edge, while both clocks are low. The game
// therefore always stops and restarts at the same point of the clk_7 cycle,
// with no clock edge lost or added on either clock.
//
module ss_gate (
    input  wire clk_14,
    input  wire clk_7,
    input  wire pause_req,      // asynchronous
    output reg  run = 1'b1,     // enable for both clock gates
    output reg  paused = 1'b0   // the game clocks are stopped
);

    reg t7 = 1'b0;
    always @(posedge clk_7) t7 <= ~t7;

    reg       t7_s = 1'b0;
    reg [1:0] req_s = 2'b00;

    always @(posedge clk_14) begin
        req_s  <= {req_s[0], pause_req};
        t7_s   <= t7;
        // t7 toggled since the last clk_14 edge: clk_7 is in its high half
        if (t7 != t7_s)
            run <= ~req_s[1];
        paused <= ~run;
    end

endmodule


//
// Host command side, on clk_74a.
//
module ss_host (
    input  wire clk_74a,

    input  wire savestate_start,
    output reg  savestate_start_ack = 1'b0,
    output reg  savestate_start_busy = 1'b0,
    output reg  savestate_start_ok = 1'b0,
    output reg  savestate_start_err = 1'b0,

    input  wire savestate_load,
    output reg  savestate_load_ack = 1'b0,
    output reg  savestate_load_busy = 1'b0,
    output reg  savestate_load_ok = 1'b0,
    output reg  savestate_load_err = 1'b0,

    output reg  save_tgl = 1'b0,    // to ss_engine
    output reg  load_tgl = 1'b0,
    input  wire done_tgl,           // from ss_engine, asynchronous
    input  wire done_err            // stable when done_tgl changes
);

    reg       start_q = 1'b0;
    reg       load_q = 1'b0;
    reg [2:0] done_s = 3'b000;
    reg [1:0] err_s = 2'b00;

    wire busy = savestate_start_busy | savestate_load_busy;

    always @(posedge clk_74a) begin
        start_q <= savestate_start;
        load_q  <= savestate_load;
        done_s  <= {done_s[1:0], done_tgl};
        err_s   <= {err_s[0], done_err};

        savestate_start_ack <= 1'b0;
        savestate_load_ack  <= 1'b0;

        if (savestate_start && !start_q) begin
            savestate_start_ack <= 1'b1;
            if (!busy) begin
                savestate_start_busy <= 1'b1;
                savestate_start_ok   <= 1'b0;
                savestate_start_err  <= 1'b0;
                save_tgl <= ~save_tgl;
            end
        end else if (savestate_load && !load_q) begin
            savestate_load_ack <= 1'b1;
            if (!busy) begin
                savestate_load_busy <= 1'b1;
                savestate_load_ok   <= 1'b0;
                savestate_load_err  <= 1'b0;
                load_tgl <= ~load_tgl;
            end
        end

        if (done_s[2] != done_s[1]) begin
            if (savestate_start_busy) begin
                savestate_start_busy <= 1'b0;
                savestate_start_ok   <= ~err_s[1];
                savestate_start_err  <= err_s[1];
            end
            if (savestate_load_busy) begin
                savestate_load_busy <= 1'b0;
                savestate_load_ok   <= ~err_s[1];
                savestate_load_err  <= err_s[1];
            end
        end
    end

endmodule


//
// Moves the state between the save state bus and PSRAM, on clk_sys.
//
module ss_engine (
    input  wire        clk,

    input  wire        save_tgl,       // asynchronous, from ss_host
    input  wire        load_tgl,
    output reg         done_tgl = 1'b0,
    output reg         done_err = 1'b0,
    input  wire [1:0]  game_id,        // asynchronous, static while running

    output reg         pause_req = 1'b0,
    input  wire        paused,         // asynchronous, from ss_gate

    // save state bus of FPGA_GAUNTLET, read data two edges after the address
    output reg  [15:0] ss_a = 16'h0,
    output reg         ss_we = 1'b0,
    output reg  [7:0]  ss_d = 8'h0,
    input  wire [7:0]  ss_q,

    // PSRAM word access through ss_mem
    output reg         mem_req = 1'b0,
    output reg         mem_we = 1'b0,
    output reg  [21:0] mem_addr = 22'h0,
    output reg  [15:0] mem_wdata = 16'h0,
    input  wire        mem_done,
    input  wire [15:0] mem_rdata
);
    import ss_pkg::*;

    reg [2:0] save_s = 3'b000;
    reg [2:0] load_s = 3'b000;
    reg [1:0] paused_s = 2'b00;
    reg [1:0] gid_s0 = 2'b00, gid_s1 = 2'b00;

    always @(posedge clk) begin
        save_s   <= {save_s[1:0], save_tgl};
        load_s   <= {load_s[1:0], load_tgl};
        paused_s <= {paused_s[0], paused};
        gid_s0   <= game_id;
        gid_s1   <= gid_s0;
    end

    wire is_paused = paused_s[1];

    function automatic [15:0] header_word(input [2:0] i, input [1:0] gid);
        case (i)
            3'd0: header_word = {8'h4E, 8'h47};    // "GN"
            3'd1: header_word = {8'h53, 8'h54};    // "TS"
            3'd2: header_word = SS_VERSION;
            3'd3: header_word = {14'h0, gid};
            3'd4: header_word = BLOB_BYTES[15:0];
            3'd5: header_word = BLOB_BYTES[31:16];
            default: header_word = 16'h0;
        endcase
    endfunction

    localparam [3:0]
        S_IDLE      = 4'd0,
        S_SV_PAUSE  = 4'd1,
        S_SV_HDR    = 4'd2,
        S_SV_RD     = 4'd3,
        S_SV_WR     = 4'd4,
        S_LD_HDR    = 4'd5,
        S_LD_PAUSE  = 4'd6,
        S_LD_RD     = 4'd7,
        S_LD_WR     = 4'd8,
        S_RESUME    = 4'd9,
        S_MEM_WAIT  = 4'd10;

    localparam [21:0] DATA_WORD0 = {6'h0, HDR_WORDS};
    localparam [15:0] LAST_WORD  = SS_WORDS - 16'd1;

    reg [3:0]  state = S_IDLE;
    reg [3:0]  ret_state = S_IDLE;
    reg [15:0] word = 16'h0;       // header word or save state bus word index
    reg        half = 1'b0;        // 0: low byte (even address), 1: high byte
    reg [1:0]  wait_cnt = 2'd0;
    reg [15:0] wbuf = 16'h0;

    always @(posedge clk) begin
        mem_req <= 1'b0;
        ss_we   <= 1'b0;

        case (state)
        S_IDLE: begin
            pause_req <= 1'b0;
            word      <= 16'h0;
            if (save_s[2] != save_s[1]) begin
                done_err  <= 1'b0;
                pause_req <= 1'b1;
                state     <= S_SV_PAUSE;
            end else if (load_s[2] != load_s[1]) begin
                done_err  <= 1'b0;
                state     <= S_LD_HDR;
            end
        end

        // ---- save ----
        S_SV_PAUSE: begin
            if (is_paused) state <= S_SV_HDR;
        end

        S_SV_HDR: begin
            mem_req   <= 1'b1;
            mem_we    <= 1'b1;
            mem_addr  <= {6'h0, word};
            mem_wdata <= header_word(word[2:0], gid_s1);
            if (word == HDR_WORDS - 16'd1) begin
                word      <= 16'h0;
                half      <= 1'b0;
                ss_a      <= 16'h0;
                wait_cnt  <= 2'd0;
                ret_state <= S_SV_RD;
            end else begin
                word      <= word + 16'd1;
                ret_state <= S_SV_HDR;
            end
            state <= S_MEM_WAIT;
        end

        S_SV_RD: begin
            // ss_a is set; its data is on ss_q from the second edge on
            wait_cnt <= wait_cnt + 2'd1;
            if (wait_cnt == 2'd2) begin
                wait_cnt <= 2'd0;
                if (!half) begin
                    wbuf[7:0] <= ss_q;
                    half      <= 1'b1;
                    ss_a      <= {word[14:0], 1'b1};
                end else begin
                    wbuf[15:8] <= ss_q;
                    half       <= 1'b0;
                    state      <= S_SV_WR;
                end
            end
        end

        S_SV_WR: begin
            mem_req   <= 1'b1;
            mem_we    <= 1'b1;
            mem_addr  <= DATA_WORD0 + {6'h0, word};
            mem_wdata <= wbuf;
            if (word == LAST_WORD) begin
                ret_state <= S_RESUME;
            end else begin
                word      <= word + 16'd1;
                ss_a      <= {word[14:0] + 15'd1, 1'b0};
                ret_state <= S_SV_RD;
            end
            state <= S_MEM_WAIT;
        end

        // ---- load ----
        S_LD_HDR: begin
            // read header words 0..5, then check them in S_MEM_WAIT
            mem_req   <= 1'b1;
            mem_we    <= 1'b0;
            mem_addr  <= {6'h0, word};
            ret_state <= S_LD_HDR;
            state     <= S_MEM_WAIT;
        end

        S_LD_PAUSE: begin
            if (is_paused) begin
                word  <= 16'h0;
                state <= S_LD_RD;
            end
        end

        S_LD_RD: begin
            mem_req   <= 1'b1;
            mem_we    <= 1'b0;
            mem_addr  <= DATA_WORD0 + {6'h0, word};
            ret_state <= S_LD_WR;
            state     <= S_MEM_WAIT;
        end

        S_LD_WR: begin
            ss_we <= 1'b1;
            if (!half) begin
                ss_a <= {word[14:0], 1'b0};
                ss_d <= wbuf[7:0];
                half <= 1'b1;
            end else begin
                ss_a <= {word[14:0], 1'b1};
                ss_d <= wbuf[15:8];
                half <= 1'b0;
                if (word == LAST_WORD) begin
                    state <= S_RESUME;
                end else begin
                    word  <= word + 16'd1;
                    state <= S_LD_RD;
                end
            end
        end

        // ---- end ----
        S_RESUME: begin
            pause_req <= 1'b0;
            // done_err was set at least one cycle before done_tgl changes
            if (!is_paused) begin
                done_tgl <= ~done_tgl;
                state    <= S_IDLE;
            end
        end

        S_MEM_WAIT: begin
            if (mem_done) begin
                wbuf  <= mem_rdata;
                state <= ret_state;
                if (ret_state == S_LD_HDR) begin
                    if (mem_rdata != header_word(word[2:0], gid_s1)) begin
                        // not a state of this format for this game: leave the game running
                        done_err <= 1'b1;
                        state    <= S_RESUME;
                    end else if (word == 16'd5) begin
                        pause_req <= 1'b1;
                        state     <= S_LD_PAUSE;
                    end else begin
                        word <= word + 16'd1;
                    end
                end
            end
        end

        default: state <= S_IDLE;
        endcase
    end

endmodule


//
// PSRAM access for the bridge loader, the bridge reader and the engine,
// on clk_sys. Bridge addresses are byte offsets from 0x40000000.
//
module ss_mem (
    input  wire        clk,

    // data_loader: one-cycle write pulses
    input  wire        ld_we,
    input  wire [27:0] ld_addr,
    input  wire [15:0] ld_data,

    // ss_bridge_rd: word reads
    input  wire        br_req,
    input  wire [21:0] br_addr,
    output reg         br_done = 1'b0,
    output reg  [15:0] br_rdata = 16'h0,

    // ss_engine
    input  wire        eng_req,
    input  wire        eng_we,
    input  wire [21:0] eng_addr,
    input  wire [15:0] eng_wdata,
    output reg         eng_done = 1'b0,
    output reg  [15:0] eng_rdata = 16'h0,

    // psram_async
    output reg         p_req = 1'b0,
    output reg         p_we = 1'b0,
    output reg  [21:0] p_addr = 22'h0,
    output reg  [15:0] p_wdata = 16'h0,
    input  wire        p_busy,
    input  wire [15:0] p_rdata
);

    reg        ld_pend = 1'b0, br_pend = 1'b0, eng_pend = 1'b0;
    reg [21:0] ld_a = 22'h0, br_a = 22'h0, eng_a = 22'h0;
    reg [15:0] ld_d = 16'h0, eng_d = 16'h0;
    reg        eng_w = 1'b0;

    localparam [1:0] OWN_LD = 2'd0, OWN_BR = 2'd1, OWN_ENG = 2'd2;
    localparam [1:0] M_IDLE = 2'd0, M_START = 2'd1, M_BUSY = 2'd2;

    reg [1:0] owner = OWN_LD;
    reg [1:0] mstate = M_IDLE;

    always @(posedge clk) begin
        p_req    <= 1'b0;
        eng_done <= 1'b0;
        br_done  <= 1'b0;

        if (ld_we) begin
            ld_pend <= 1'b1;
            ld_a    <= ld_addr[22:1];
            ld_d    <= ld_data;
        end
        if (br_req) begin
            br_pend <= 1'b1;
            br_a    <= br_addr;
        end
        if (eng_req) begin
            eng_pend <= 1'b1;
            eng_a    <= eng_addr;
            eng_w    <= eng_we;
            eng_d    <= eng_wdata;
        end

        case (mstate)
        M_IDLE: begin
            if (!p_busy) begin
                if (ld_pend) begin
                    ld_pend <= 1'b0;
                    owner   <= OWN_LD;
                    p_req   <= 1'b1;
                    p_we    <= 1'b1;
                    p_addr  <= ld_a;
                    p_wdata <= ld_d;
                    mstate  <= M_START;
                end else if (br_pend) begin
                    br_pend <= 1'b0;
                    owner   <= OWN_BR;
                    p_req   <= 1'b1;
                    p_we    <= 1'b0;
                    p_addr  <= br_a;
                    mstate  <= M_START;
                end else if (eng_pend) begin
                    eng_pend <= 1'b0;
                    owner    <= OWN_ENG;
                    p_req    <= 1'b1;
                    p_we     <= eng_w;
                    p_addr   <= eng_a;
                    p_wdata  <= eng_d;
                    mstate   <= M_START;
                end
            end
        end
        M_START: begin
            // psram_async takes the request on this edge
            mstate <= M_BUSY;
        end
        M_BUSY: begin
            if (!p_busy) begin
                mstate <= M_IDLE;
                if (owner == OWN_BR) begin
                    br_rdata <= p_rdata;
                    br_done  <= 1'b1;
                end
                if (owner == OWN_ENG) begin
                    eng_rdata <= p_rdata;
                    eng_done  <= 1'b1;
                end
            end
        end
        default: mstate <= M_IDLE;
        endcase
    end

endmodule


//
// Bridge reads of the blob at 0x40000000.
//
// A PSRAM read takes about 0.2 us, so each 32-bit bridge read needs two of
// them. The Pocket reads the blob in order and takes the data at its next read
// strobe, so after each read the next 32-bit word is fetched ahead. Writes to
// the blob and save state commands discard the fetched word.
//
module ss_bridge_rd (
    input  wire        clk_74a,
    input  wire        bridge_rd,
    input  wire [31:0] bridge_addr,
    output reg  [31:0] bridge_rd_data = 32'h0,
    input  wire        flush,           // clk_74a: blob written or save state running

    input  wire        clk_sys,
    output reg         br_req = 1'b0,   // to ss_mem, on clk_sys
    output reg  [21:0] br_addr = 22'h0,
    input  wire        br_done,
    input  wire [15:0] br_rdata
);

    // ---- clk_74a ----
    reg        rd_q = 1'b0;
    reg [25:0] want = 26'h0;            // 32-bit word index the Pocket asked for
    reg        want_pend = 1'b0;
    reg        pf_valid = 1'b0;
    reg [25:0] pf_addr = 26'h0;
    reg [31:0] pf_data = 32'h0;
    reg        f_busy = 1'b0;           // a fetch is in flight
    reg        f_stale = 1'b0;          // flushed while in flight
    reg [25:0] f_addr = 26'h0;          // stable while f_busy
    reg        f_tgl = 1'b0;
    reg        next_pend = 1'b0;        // fetch ahead of next_addr when idle
    reg [25:0] next_addr = 26'h0;

    wire        f_done_tgl;
    wire [31:0] f_data;                 // stable when f_done_tgl changes
    reg  [2:0]  done_s = 3'b000;

    always @(posedge clk_74a) begin
        rd_q   <= bridge_rd;
        done_s <= {done_s[1:0], f_done_tgl};

        if (bridge_rd && !rd_q && bridge_addr[31:28] == 4'h4) begin
            want      <= bridge_addr[27:2];
            want_pend <= 1'b1;
        end else if (want_pend && pf_valid && pf_addr == want) begin
            bridge_rd_data <= pf_data;
            want_pend <= 1'b0;
            pf_valid  <= 1'b0;
            next_pend <= 1'b1;
            next_addr <= want + 26'd1;
        end else if (!f_busy && !flush) begin
            if (want_pend && !(pf_valid && pf_addr == want)) begin
                f_busy  <= 1'b1;
                f_stale <= 1'b0;
                f_addr  <= want;
                f_tgl   <= ~f_tgl;
            end else if (!want_pend && next_pend && !pf_valid) begin
                next_pend <= 1'b0;
                f_busy  <= 1'b1;
                f_stale <= 1'b0;
                f_addr  <= next_addr;
                f_tgl   <= ~f_tgl;
            end
        end

        // after the read handling, so a fetch that lands while a word is
        // served is kept
        if (done_s[2] != done_s[1]) begin
            f_busy <= 1'b0;
            if (!f_stale && !flush) begin
                pf_valid <= 1'b1;
                pf_addr  <= f_addr;
                pf_data  <= f_data;
            end
        end

        if (flush) begin
            pf_valid  <= 1'b0;
            next_pend <= 1'b0;
            if (f_busy) f_stale <= 1'b1;
        end
    end

    // ---- clk_sys ----
    reg [2:0]  req_s = 3'b000;
    reg [1:0]  step = 2'd0;             // 0 idle, 1 first word, 2 second word
    reg [15:0] w0 = 16'h0;
    reg [31:0] data_r = 32'h0;
    reg        done_r = 1'b0;
    assign f_data     = data_r;
    assign f_done_tgl = done_r;

    always @(posedge clk_sys) begin
        req_s  <= {req_s[1:0], f_tgl};
        br_req <= 1'b0;

        case (step)
        2'd0: if (req_s[2] != req_s[1]) begin
            br_req  <= 1'b1;
            br_addr <= {f_addr[20:0], 1'b0};
            step    <= 2'd1;
        end
        2'd1: if (br_done) begin
            w0      <= br_rdata;
            br_req  <= 1'b1;
            br_addr <= {f_addr[20:0], 1'b1};
            step    <= 2'd2;
        end
        2'd2: if (br_done) begin
            // file byte order: low byte of each PSRAM word first, first word first
            data_r <= {w0[7:0], w0[15:8], br_rdata[7:0], br_rdata[15:8]};
            step   <= 2'd3;
        end
        2'd3: begin
            // data_r settles a cycle before the toggle
            done_r <= ~done_r;
            step   <= 2'd0;
        end
        endcase
    end

endmodule

`default_nettype wire
