//
// Single-word access to one die of the Pocket's cellular PSRAM
// (AS1C8M16PL-70, address/data multiplexed) in its power-up asynchronous mode.
//
// The phase lengths follow the asynchronous timing used by Adam Gastineau's
// psram.sv (analogue-pocket-utils, MIT): ADV# low for at least 5 ns with the
// address set up, address held 2 ns after ADV# rises, write pulse at least
// 45 ns, data set up 20 ns before WE# rises, access time 70 ns from ADV#.
// Each phase here is a whole number of clock cycles with margin above those
// minimums, so the controller is slow but has slack at any clock up to 100 MHz.
//
// req is sampled only when busy is low. A read returns data on rdata with a
// one-cycle rvalid pulse; a write ends when busy falls.
//
// Always die 0 (CE0#), and never the die's last word, which holds the
// configuration register software-access sequence.
//

`default_nettype none

module psram_async #(
    parameter ADV_CYCLES   = 2,     // ADV# low
    parameter TOTAL_CYCLES = 12     // ADV# falling to data capture / WE# rising
) (
    input  wire         clk,

    input  wire         req,
    input  wire         we,
    input  wire [21:0]  addr,       // 16-bit word address
    input  wire [15:0]  wdata,
    output reg          busy = 1'b0,
    output reg  [15:0]  rdata = 16'h0,
    output reg          rvalid = 1'b0,

    output reg  [21:16] cram_a = 6'h0,
    inout  wire [15:0]  cram_dq,
    output wire         cram_clk,
    output reg          cram_adv_n = 1'b1,
    output wire         cram_cre,
    output reg          cram_ce0_n = 1'b1,
    output wire         cram_ce1_n,
    output reg          cram_oe_n = 1'b1,
    output reg          cram_we_n = 1'b1,
    output reg          cram_ub_n = 1'b1,
    output reg          cram_lb_n = 1'b1
);

    assign cram_clk   = 1'b0;
    assign cram_cre   = 1'b0;
    assign cram_ce1_n = 1'b1;

    reg        dq_oe = 1'b0;
    reg [15:0] dq_out = 16'h0;
    assign cram_dq = dq_oe ? dq_out : 16'hZZZZ;

    reg [4:0]  cycle = 5'd0;
    reg        is_write = 1'b0;
    reg [15:0] wdata_l = 16'h0;

    always @(posedge clk) begin
        rvalid <= 1'b0;

        if (!busy) begin
            if (req) begin
                busy       <= 1'b1;
                is_write   <= we;
                wdata_l    <= wdata;
                cycle      <= 5'd1;

                cram_a     <= addr[21:16];
                dq_out     <= addr[15:0];
                dq_oe      <= 1'b1;
                cram_ce0_n <= 1'b0;
                cram_adv_n <= 1'b0;
                cram_ub_n  <= 1'b0;
                cram_lb_n  <= 1'b0;
                cram_we_n  <= ~we;
            end
        end else begin
            cycle <= cycle + 5'd1;

            // address phase ends: ADV# rises, address is held one more cycle
            if (cycle == ADV_CYCLES)
                cram_adv_n <= 1'b1;
            if (cycle == ADV_CYCLES + 1)
                dq_oe <= 1'b0;

            // data phase
            if (cycle == ADV_CYCLES + 2) begin
                if (is_write) begin
                    dq_out <= wdata_l;
                    dq_oe  <= 1'b1;
                end else begin
                    cram_oe_n <= 1'b0;
                end
            end

            if (cycle == TOTAL_CYCLES) begin
                if (!is_write) begin
                    rdata  <= cram_dq;
                    rvalid <= 1'b1;
                end
                cram_we_n  <= 1'b1;
                cram_oe_n  <= 1'b1;
                cram_ce0_n <= 1'b1;
                cram_ub_n  <= 1'b1;
                cram_lb_n  <= 1'b1;
            end

            // one idle cycle with CE# high, and the write data held past WE#
            if (cycle == TOTAL_CYCLES + 1) begin
                dq_oe <= 1'b0;
                busy  <= 1'b0;
            end
        end
    end

endmodule

`default_nettype wire
