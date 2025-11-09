// =============================================================================
// I2C Slave Register Interface Testbench
// =============================================================================

`timescale 1ns/1ps

module tb_i2c_slave_regs;

    // Parameters
    localparam SLAVE_ADDR = 7'h50;
    localparam CLK_PERIOD = 10;  // 100 MHz system clock
    localparam I2C_PERIOD = 10000;  // 100 kHz I2C clock
    
    // DUT signals
    logic        clk;
    logic        rst_n;
    logic        scl_i;
    wire         sda_io;
    logic [15:0] reg_array [0:15];
    logic [15:0] reg_in [0:15];
    logic [15:0] reg_rd_mask;
    logic        i2c_active;
    logic        reg_write_strobe;
    logic [3:0]  reg_addr_written;
    
    // Testbench variables
    logic sda_drive;
    logic sda_out;
    
    // SDA tri-state control
    assign sda_io = sda_drive ? sda_out : 1'bz;
    
    // Instantiate DUT
    i2c_slave_regs #(
        .SLAVE_ADDR(SLAVE_ADDR)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .scl_i(scl_i),
        .sda_io(sda_io),
        .reg_array(reg_array),
        .reg_in(reg_in),
        .reg_rd_mask(reg_rd_mask),
        .i2c_active(i2c_active),
        .reg_write_strobe(reg_write_strobe),
        .reg_addr_written(reg_addr_written)
    );
    
    // Clock generation
    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end
    
    // =========================================================================
    // I2C Bus Tasks
    // =========================================================================
    
    // Generate START condition
    task i2c_start();
        sda_drive = 1;
        sda_out = 1;
        scl_i = 1;
        #(I2C_PERIOD/2);
        sda_out = 0;  // SDA falls while SCL high
        #(I2C_PERIOD/2);
        scl_i = 0;
        #(I2C_PERIOD/2);
    endtask
    
    // Generate STOP condition
    task i2c_stop();
        sda_drive = 1;
        scl_i = 0;
        sda_out = 0;
        #(I2C_PERIOD/2);
        scl_i = 1;
        #(I2C_PERIOD/2);
        sda_out = 1;  // SDA rises while SCL high
        #(I2C_PERIOD);
    endtask
    
    // Send a byte and check ACK
    task i2c_write_byte(input [7:0] data, output logic ack);
        int i;
        sda_drive = 1;
        
        for (i = 7; i >= 0; i--) begin
            scl_i = 0;
            sda_out = data[i];
            #(I2C_PERIOD/2);
            scl_i = 1;
            #(I2C_PERIOD/2);
        end
        
        // Release SDA and read ACK
        scl_i = 0;
        sda_drive = 0;
        #(I2C_PERIOD/2);
        scl_i = 1;
        #(I2C_PERIOD/4);
        ack = !sda_io;  // ACK is active low
        #(I2C_PERIOD/4);
        scl_i = 0;
        #(I2C_PERIOD/2);
    endtask
    
    // Read a byte and send ACK/NACK
    task i2c_read_byte(output [7:0] data, input logic ack);
        int i;
        sda_drive = 0;  // Release SDA
        
        for (i = 7; i >= 0; i--) begin
            scl_i = 0;
            #(I2C_PERIOD/2);
            scl_i = 1;
            #(I2C_PERIOD/4);
            data[i] = sda_io;
            #(I2C_PERIOD/4);
        end
        
        // Send ACK/NACK
        scl_i = 0;
        sda_drive = 1;
        sda_out = !ack;  // ACK is active low
        #(I2C_PERIOD/2);
        scl_i = 1;
        #(I2C_PERIOD/2);
        scl_i = 0;
        #(I2C_PERIOD/2);
    endtask
    
    // Write to a register
    task write_register(input [3:0] addr, input [15:0] data);
        logic ack;
        
        $display("[%0t] Writing 0x%04X to register %0d", $time, data, addr);
        
        i2c_start();
        
        // Send slave address + write bit
        i2c_write_byte({SLAVE_ADDR, 1'b0}, ack);
        if (!ack) $display("ERROR: No ACK for slave address");
        
        // Send register address
        i2c_write_byte({4'h0, addr}, ack);
        if (!ack) $display("ERROR: No ACK for register address");
        
        // Send high byte
        i2c_write_byte(data[15:8], ack);
        if (!ack) $display("ERROR: No ACK for data high byte");
        
        // Send low byte
        i2c_write_byte(data[7:0], ack);
        if (!ack) $display("ERROR: No ACK for data low byte");
        
        i2c_stop();
        #(I2C_PERIOD * 2);
    endtask
    
    // Read from a register
    task read_register(input [3:0] addr, output [15:0] data);
        logic ack;
        logic [7:0] data_hi, data_lo;
        
        $display("[%0t] Reading from register %0d", $time, addr);
        
        // Write phase: send register address
        i2c_start();
        i2c_write_byte({SLAVE_ADDR, 1'b0}, ack);
        if (!ack) $display("ERROR: No ACK for slave address (write)");
        
        i2c_write_byte({4'h0, addr}, ack);
        if (!ack) $display("ERROR: No ACK for register address");
        
        // Read phase: repeated start and read data
        i2c_start();  // Repeated START
        i2c_write_byte({SLAVE_ADDR, 1'b1}, ack);
        if (!ack) $display("ERROR: No ACK for slave address (read)");
        
        i2c_read_byte(data_hi, 1'b1);  // ACK after high byte
        i2c_read_byte(data_lo, 1'b0);  // NACK after low byte
        
        i2c_stop();
        
        data = {data_hi, data_lo};
        $display("[%0t] Read 0x%04X from register %0d", $time, data, addr);
        #(I2C_PERIOD * 2);
    endtask
    
    // =========================================================================
    // Test Sequence
    // =========================================================================
    
    initial begin
        // Initialize signals
        rst_n = 0;
        scl_i = 1;
        sda_drive = 0;
        sda_out = 1;
        reg_rd_mask = 16'h0000;  // Use internal register array
        
        // Initialize register inputs (not used unless masked)
        for (int i = 0; i < 16; i++) begin
            reg_in[i] = 16'hAA00 + i;
        end
        
        // Reset
        #(CLK_PERIOD * 10);
        rst_n = 1;
        #(CLK_PERIOD * 10);
        
        $display("\n=== I2C Slave Register Test ===\n");
        
        // Test 1: Write to registers
        $display("Test 1: Writing to registers");
        write_register(4'd0, 16'h1234);
        write_register(4'd1, 16'h5678);
        write_register(4'd5, 16'hABCD);
        write_register(4'd15, 16'hDEAD);
        
        // Test 2: Read back written registers
        $display("\nTest 2: Reading back registers");
        logic [15:0] read_data;
        read_register(4'd0, read_data);
        if (read_data != 16'h1234) $display("ERROR: Register 0 mismatch!");
        
        read_register(4'd1, read_data);
        if (read_data != 16'h5678) $display("ERROR: Register 1 mismatch!");
        
        read_register(4'd5, read_data);
        if (read_data != 16'hABCD) $display("ERROR: Register 5 mismatch!");
        
        read_register(4'd15, read_data);
        if (read_data != 16'hDEAD) $display("ERROR: Register 15 mismatch!");
        
        // Test 3: Test read mask (using external register input)
        $display("\nTest 3: Testing read mask with external register");
        reg_rd_mask = 16'h0008;  // Use external input for register 3
        reg_in[3] = 16'hBEEF;
        
        read_register(4'd3, read_data);
        if (read_data != 16'hBEEF) $display("ERROR: Register 3 read mask failed!");
        
        // Test 4: Write and immediate read
        $display("\nTest 4: Write-read sequence");
        write_register(4'd7, 16'hCAFE);
        read_register(4'd7, read_data);
        if (read_data != 16'hCAFE) $display("ERROR: Register 7 write-read failed!");
        
        // Test 5: Test all registers
        $display("\nTest 5: Testing all registers");
        for (int i = 0; i < 16; i++) begin
            write_register(i[3:0], 16'h1000 + i);
        end
        
        for (int i = 0; i < 16; i++) begin
            read_register(i[3:0], read_data);
            if (read_data != (16'h1000 + i)) begin
                $display("ERROR: Register %0d mismatch! Expected 0x%04X, got 0x%04X", 
                         i, 16'h1000 + i, read_data);
            end
        end
        
        $display("\n=== Test Complete ===\n");
        #(I2C_PERIOD * 10);
        $finish;
    end
    
    // Monitor register writes
    always @(posedge reg_write_strobe) begin
        $display("[%0t] Register %0d written: 0x%04X", 
                 $time, reg_addr_written, reg_array[reg_addr_written]);
    end
    
    // Timeout watchdog
    initial begin
        #(I2C_PERIOD * 10000);
        $display("ERROR: Simulation timeout!");
        $finish;
    end

endmodule
