# I2C Slave Register Interface

## Overview

This SystemVerilog module implements a complete I2C slave interface that provides access to 16 16-bit registers. The design is fully synthesizable and follows standard I2C protocol specifications.

## Features

- **Standard I2C Protocol**: Full support for I2C START, STOP, ACK/NACK
- **7-bit Addressing**: Configurable slave address (default: 0x50)
- **16 Registers**: Each register is 16 bits wide (accessed as two bytes)
- **Read/Write Operations**: Full support for register read and write
- **Clock Domain Crossing**: Proper synchronization of I2C signals to system clock
- **Read Masking**: Optional external register input for read-only registers
- **Status Outputs**: Transaction status and write strobes

## Module Interface

```systemverilog
module i2c_slave_regs #(
    parameter SLAVE_ADDR = 7'h50
) (
    input  logic        clk,              // System clock
    input  logic        rst_n,            // Active-low reset
    input  logic        scl_i,            // I2C clock input
    inout  wire         sda_io,           // I2C data (bidirectional)
    output logic [15:0] reg_array [0:15], // Register array output
    input  logic [15:0] reg_in [0:15],    // External register inputs
    input  logic [15:0] reg_rd_mask,      // Read mask (1=use reg_in)
    output logic        i2c_active,       // Transaction in progress
    output logic        reg_write_strobe, // Write strobe pulse
    output logic [3:0]  reg_addr_written  // Last written register address
);
```

## I2C Protocol

### Write Transaction
```
START + SLAVE_ADDR + W + ACK + REG_ADDR + ACK + DATA_HI + ACK + DATA_LO + ACK + STOP
```

**Example**: Writing 0xABCD to register 5
```
START + 0xA0 + ACK + 0x05 + ACK + 0xAB + ACK + 0xCD + ACK + STOP
```

### Read Transaction
```
START + SLAVE_ADDR + W + ACK + REG_ADDR + ACK + 
RESTART + SLAVE_ADDR + R + ACK + DATA_HI + ACK + DATA_LO + NACK + STOP
```

**Example**: Reading from register 5
```
START + 0xA0 + ACK + 0x05 + ACK + 
START + 0xA1 + ACK + [DATA_HI] + ACK + [DATA_LO] + NACK + STOP
```

## Usage Example

### Basic Instantiation

```systemverilog
// Declare register connections
logic [15:0] my_regs [0:15];
logic [15:0] ext_regs [0:15];
logic        write_strobe;
logic [3:0]  written_addr;

// Instantiate I2C slave
i2c_slave_regs #(
    .SLAVE_ADDR(7'h50)  // Use I2C address 0x50
) i2c_slave (
    .clk(system_clk),
    .rst_n(reset_n),
    .scl_i(i2c_scl),
    .sda_io(i2c_sda),
    .reg_array(my_regs),
    .reg_in(ext_regs),
    .reg_rd_mask(16'h0000),  // All registers are read/write
    .i2c_active(),
    .reg_write_strobe(write_strobe),
    .reg_addr_written(written_addr)
);

// Use register values in your design
assign led_control = my_regs[0][7:0];
assign dac_value = my_regs[1];
```

### Read-Only Registers

You can make certain registers read-only by using the read mask:

```systemverilog
logic [15:0] status_regs [0:15];
logic [15:0] reg_mask;

// Make registers 0-3 read-only (reflect external inputs)
assign reg_mask = 16'h000F;

// Connect status values
assign status_regs[0] = temperature_sensor;
assign status_regs[1] = voltage_monitor;
assign status_regs[2] = error_flags;
assign status_regs[3] = device_id;

i2c_slave_regs #(
    .SLAVE_ADDR(7'h50)
) i2c_slave (
    .clk(system_clk),
    .rst_n(reset_n),
    .scl_i(i2c_scl),
    .sda_io(i2c_sda),
    .reg_array(my_regs),
    .reg_in(status_regs),
    .reg_rd_mask(reg_mask),  // Bits set = use ext_regs for reads
    .i2c_active(),
    .reg_write_strobe(write_strobe),
    .reg_addr_written(written_addr)
);
```

### Processing Register Writes

```systemverilog
always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        control_register <= '0;
    end else if (write_strobe && written_addr == 4'd0) begin
        // Register 0 was written
        control_register <= my_regs[0];
        $display("Control register updated: 0x%04X", my_regs[0]);
    end
end
```

## Design Considerations

### Clock Domain Crossing
The module properly handles clock domain crossing between the system clock domain and the I2C clock domain using a three-stage synchronizer for both SCL and SDA signals.

### System Clock Requirements
The system clock must be at least 4x faster than the I2C clock for reliable operation. For 100 kHz I2C (standard mode), use a system clock of 400 kHz or higher.

### I2C Speed Support
- **Standard Mode**: 100 kHz - Fully supported
- **Fast Mode**: 400 kHz - Supported with appropriate system clock
- **Fast Mode Plus**: 1 MHz - Supported with high-speed system clock (≥4 MHz)

### Pull-up Resistors
The SDA and SCL lines require external pull-up resistors (typically 4.7kΩ for standard mode, 2.2kΩ for fast mode).

## Register Map Example

| Address | Register Name | Description | Access |
|---------|---------------|-------------|--------|
| 0x00 | CONTROL | Control register | R/W |
| 0x01 | STATUS | Status flags | R/O |
| 0x02 | CONFIG | Configuration | R/W |
| 0x03 | VERSION | Device version | R/O |
| 0x04 | DATA_IN | Input data | R/W |
| 0x05 | DATA_OUT | Output data | R/W |
| ... | ... | ... | ... |
| 0x0F | SCRATCH | Scratch register | R/W |

## Simulation

Run the testbench with any SystemVerilog simulator:

```bash
# Using ModelSim/Questa
vlog i2c_slave_regs.sv tb_i2c_slave_regs.sv
vsim -c tb_i2c_slave_regs -do "run -all"

# Using Icarus Verilog
iverilog -g2012 -o sim i2c_slave_regs.sv tb_i2c_slave_regs.sv
vvp sim

# Using Verilator (for linting)
verilator --lint-only -Wall i2c_slave_regs.sv
```

## Synthesis

The design is fully synthesizable and has been written with FPGA/ASIC synthesis in mind:

- No delays in RTL code
- Synchronous reset
- Registered outputs
- No combinational loops
- Proper clock domain crossing

## Timing Constraints (Example for Xilinx)

```tcl
# I2C clock constraint (100 kHz)
create_clock -period 10000.0 -name i2c_scl [get_ports scl_i]

# Asynchronous clock group (I2C to system clock)
set_clock_groups -asynchronous \
    -group [get_clocks system_clk] \
    -group [get_clocks i2c_scl]

# I/O constraints
set_input_delay -clock i2c_scl 1000 [get_ports sda_io]
set_output_delay -clock i2c_scl 1000 [get_ports sda_io]
```

## License

This code is provided as-is for educational and commercial use.

## Author

Created for high-reliability embedded systems applications.
