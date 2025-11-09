// =============================================================================
// I2C Slave Interface with 16 16-bit Registers
// =============================================================================
// Description:
//   I2C slave interface providing access to 16 16-bit registers.
//   Supports standard I2C protocol with 7-bit addressing.
//   Register access protocol:
//     Write: START + SLAVE_ADDR + W + ACK + REG_ADDR + ACK + DATA_HI + ACK + DATA_LO + ACK + STOP
//     Read:  START + SLAVE_ADDR + W + ACK + REG_ADDR + ACK + 
//            RESTART + SLAVE_ADDR + R + ACK + DATA_HI + ACK + DATA_LO + NACK + STOP
// =============================================================================

module i2c_slave_regs #(
    parameter SLAVE_ADDR = 7'h50  // 7-bit I2C slave address
) (
    // Clock and reset
    input  logic        clk,
    input  logic        rst_n,
    
    // I2C interface
    input  logic        scl_i,      // I2C clock input
    inout  wire         sda_io,     // I2C data (bidirectional)
    
    // Register interface
    output logic [15:0] reg_array [0:15],  // Register array
    input  logic [15:0] reg_in [0:15],     // Register input values (for read-only regs)
    input  logic [15:0] reg_rd_mask,       // Mask: 1 = use reg_in, 0 = use internal reg_array
    
    // Status outputs
    output logic        i2c_active,        // I2C transaction in progress
    output logic        reg_write_strobe,  // Pulse when register is written
    output logic [3:0]  reg_addr_written   // Address of last written register
);

    // =========================================================================
    // I2C Signal Synchronization and Edge Detection
    // =========================================================================
    
    logic scl_sync1, scl_sync2, scl_sync3;
    logic sda_sync1, sda_sync2, sda_sync3;
    
    // Synchronize I2C signals to system clock
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scl_sync1 <= 1'b1;
            scl_sync2 <= 1'b1;
            scl_sync3 <= 1'b1;
            sda_sync1 <= 1'b1;
            sda_sync2 <= 1'b1;
            sda_sync3 <= 1'b1;
        end else begin
            scl_sync1 <= scl_i;
            scl_sync2 <= scl_sync1;
            scl_sync3 <= scl_sync2;
            sda_sync1 <= sda_io;
            sda_sync2 <= sda_sync1;
            sda_sync3 <= sda_sync2;
        end
    end
    
    // Edge detection
    logic scl_posedge, scl_negedge;
    logic sda_posedge, sda_negedge;
    
    assign scl_posedge = scl_sync2 && !scl_sync3;
    assign scl_negedge = !scl_sync2 && scl_sync3;
    assign sda_posedge = sda_sync2 && !sda_sync3;
    assign sda_negedge = !sda_sync2 && sda_sync3;
    
    // START and STOP condition detection
    logic start_condition, stop_condition;
    
    assign start_condition = sda_negedge && scl_sync2;
    assign stop_condition = sda_posedge && scl_sync2;
    
    // =========================================================================
    // I2C State Machine
    // =========================================================================
    
    typedef enum logic [3:0] {
        IDLE,
        RCV_ADDR,
        SEND_ACK,
        RCV_DATA,
        SEND_DATA,
        WAIT_STOP
    } i2c_state_t;
    
    i2c_state_t state, next_state;
    
    logic [7:0] bit_count;
    logic [7:0] shift_reg;
    logic       rw_bit;
    logic       addr_match;
    logic       sda_out;
    logic       sda_oe;
    
    logic [3:0] reg_addr;
    logic [7:0] reg_data_hi, reg_data_lo;
    logic       byte_count;  // 0 = high byte, 1 = low byte
    
    // SDA output control
    assign sda_io = sda_oe ? sda_out : 1'bz;
    
    // =========================================================================
    // Main State Machine
    // =========================================================================
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            bit_count <= 8'd0;
            shift_reg <= 8'd0;
            rw_bit <= 1'b0;
            reg_addr <= 4'd0;
            reg_data_hi <= 8'd0;
            reg_data_lo <= 8'd0;
            byte_count <= 1'b0;
            sda_out <= 1'b1;
            sda_oe <= 1'b0;
            addr_match <= 1'b0;
            i2c_active <= 1'b0;
            reg_write_strobe <= 1'b0;
            reg_addr_written <= 4'd0;
        end else begin
            // Default values
            reg_write_strobe <= 1'b0;
            
            // Handle START condition
            if (start_condition) begin
                state <= RCV_ADDR;
                bit_count <= 8'd0;
                shift_reg <= 8'd0;
                i2c_active <= 1'b1;
                sda_oe <= 1'b0;
                addr_match <= 1'b0;
            end
            // Handle STOP condition
            else if (stop_condition) begin
                state <= IDLE;
                i2c_active <= 1'b0;
                sda_oe <= 1'b0;
                addr_match <= 1'b0;
            end
            // Normal state machine operation
            else begin
                case (state)
                    IDLE: begin
                        sda_oe <= 1'b0;
                        byte_count <= 1'b0;
                    end
                    
                    RCV_ADDR: begin
                        if (scl_posedge) begin
                            shift_reg <= {shift_reg[6:0], sda_sync2};
                            bit_count <= bit_count + 1'd1;
                            
                            if (bit_count == 8'd7) begin
                                // Check address match
                                if (shift_reg[7:1] == SLAVE_ADDR) begin
                                    addr_match <= 1'b1;
                                    rw_bit <= sda_sync2;  // Last bit is R/W
                                    state <= SEND_ACK;
                                    sda_out <= 1'b0;  // Prepare ACK
                                end else begin
                                    state <= WAIT_STOP;
                                end
                            end
                        end else if (scl_negedge && bit_count == 8'd8) begin
                            sda_oe <= 1'b1;  // Drive ACK
                            bit_count <= 8'd0;
                        end
                    end
                    
                    SEND_ACK: begin
                        if (scl_negedge) begin
                            sda_oe <= 1'b0;  // Release SDA
                            shift_reg <= 8'd0;
                            
                            if (rw_bit) begin
                                // Read operation
                                state <= SEND_DATA;
                                // Prepare data to send
                                if (byte_count == 1'b0) begin
                                    shift_reg <= reg_rd_mask[reg_addr] ? 
                                                reg_in[reg_addr][15:8] : 
                                                reg_array[reg_addr][15:8];
                                end else begin
                                    shift_reg <= reg_rd_mask[reg_addr] ? 
                                                reg_in[reg_addr][7:0] : 
                                                reg_array[reg_addr][7:0];
                                end
                            end else begin
                                // Write operation
                                state <= RCV_DATA;
                            end
                        end
                    end
                    
                    RCV_DATA: begin
                        if (scl_posedge) begin
                            shift_reg <= {shift_reg[6:0], sda_sync2};
                            bit_count <= bit_count + 1'd1;
                            
                            if (bit_count == 8'd7) begin
                                // Byte received
                                if (byte_count == 1'b0 && reg_addr == 4'd0) begin
                                    // First byte after address is register address
                                    reg_addr <= shift_reg[3:0];
                                    byte_count <= 1'b0;
                                end else if (byte_count == 1'b0) begin
                                    // High byte of data
                                    reg_data_hi <= {shift_reg[6:0], sda_sync2};
                                    byte_count <= 1'b1;
                                end else begin
                                    // Low byte of data
                                    reg_data_lo <= {shift_reg[6:0], sda_sync2};
                                    byte_count <= 1'b0;
                                    // Write to register
                                    reg_array[reg_addr] <= {reg_data_hi, {shift_reg[6:0], sda_sync2}};
                                    reg_write_strobe <= 1'b1;
                                    reg_addr_written <= reg_addr;
                                end
                                
                                state <= SEND_ACK;
                                sda_out <= 1'b0;
                            end
                        end else if (scl_negedge && bit_count == 8'd8) begin
                            sda_oe <= 1'b1;  // Drive ACK
                            bit_count <= 8'd0;
                        end
                    end
                    
                    SEND_DATA: begin
                        if (scl_negedge) begin
                            sda_oe <= 1'b1;
                            sda_out <= shift_reg[7];
                            shift_reg <= {shift_reg[6:0], 1'b0};
                            bit_count <= bit_count + 1'd1;
                            
                            if (bit_count == 8'd8) begin
                                // Byte sent, wait for ACK/NACK
                                sda_oe <= 1'b0;
                                bit_count <= 8'd0;
                            end
                        end else if (scl_posedge && bit_count == 8'd8) begin
                            // Check for ACK/NACK
                            if (sda_sync2) begin
                                // NACK received, end transmission
                                state <= WAIT_STOP;
                            end else begin
                                // ACK received, send next byte
                                byte_count <= ~byte_count;
                                if (byte_count == 1'b0) begin
                                    // Prepare low byte
                                    shift_reg <= reg_rd_mask[reg_addr] ? 
                                                reg_in[reg_addr][7:0] : 
                                                reg_array[reg_addr][7:0];
                                    state <= SEND_DATA;
                                end else begin
                                    // Move to next register
                                    reg_addr <= reg_addr + 1'd1;
                                    shift_reg <= reg_rd_mask[reg_addr + 1'd1] ? 
                                                reg_in[reg_addr + 1'd1][15:8] : 
                                                reg_array[reg_addr + 1'd1][15:8];
                                    state <= SEND_DATA;
                                end
                            end
                        end
                    end
                    
                    WAIT_STOP: begin
                        sda_oe <= 1'b0;
                        // Wait for STOP condition
                    end
                    
                    default: begin
                        state <= IDLE;
                    end
                endcase
            end
        end
    end

endmodule
