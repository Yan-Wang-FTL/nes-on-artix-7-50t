
/*
 * Description : Defines
 * Author      : Deltsov Ignatiy
 * License     : MIT, See LICENSE for details
 */


/* Enable or disable block RAM initialization. */

//`define INITIALIZE_MEMORY


/* In simulation, randomize registers that lack
 * an explicit initial value. Also randomize block RAM
 * when INITIALIZE_MEMORY is disabled. */

//`define SIMULATION


`ifdef INITIALIZE_MEMORY
    `define MEM_INIT_VAL 1'b0
`else
    `define MEM_INIT_VAL 1'bx
`endif


`ifdef SIMULATION
    `define MEM_SIM "TRUE"
`else
    `define MEM_SIM "FALSE"
`endif
