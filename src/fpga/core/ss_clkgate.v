//
// Glitch-free clock gate on a Cyclone V clock control block.
//
// The block registers ena on the falling edge of inclk, so outclk only
// starts or stops while inclk is low and never produces a short pulse.
//

`default_nettype none

module ss_clkgate (
    input  wire inclk,
    input  wire ena,
    output wire outclk
);

    cyclonev_clkena #(
        .clock_type        ("Global Clock"),
        .ena_register_mode ("falling edge"),
        .lpm_type          ("cyclonev_clkena")
    ) clkena (
        .inclk  ( inclk ),
        .ena    ( ena ),
        .enaout ( ),
        .outclk ( outclk )
    );

endmodule

`default_nettype wire
