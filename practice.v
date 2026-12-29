`timescale 1ns / 1ps

// 1. Program Counter (active-low async reset)
module P_C (
    input  wire        clk,
    input  wire        rst,
    input  wire [31:0] PC_NEXT,
    output reg  [31:0] PC
);
    always @(posedge clk or negedge rst) begin
        if (!rst)
            PC <= 32'd0;
        else
            PC <= PC_NEXT;
    end
endmodule

// 2. Instruction Memory (word-aligned, 1024 x 32-bit)
module Instr_Mem (
    input  wire        rst,
    input  wire [31:0] A,
    output wire [31:0] RD
);
    reg [31:0] Mem [0:1023];

    assign RD = (!rst) ? 32'd0 : Mem[A[11:2]];

    initial begin
        Mem[0] = 32'hFFC4A303; // lw x6, -4(x9) smoke-test instruction
    end
endmodule

// 3. Register File (32 x 32, x0 hardwired to 0)
module Reg_File (
    input  wire        clk,
    input  wire        rst,
    input  wire        WE3,
    input  wire [4:0]  A1,
    input  wire [4:0]  A2,
    input  wire [4:0]  A3,
    input  wire [31:0] WD3,
    output wire [31:0] RD1,
    output wire [31:0] RD2
);
    reg [31:0] rf [0:31];
    integer i;

    always @(posedge clk or negedge rst) begin
        if (!rst) begin
            for (i = 0; i < 32; i = i + 1)
                rf[i] <= 32'd0;
        end else if (WE3 && (A3 != 5'd0)) begin
            rf[A3] <= WD3;
        end
    end

    assign RD1 = (A1 == 5'd0) ? 32'd0 : rf[A1];
    assign RD2 = (A2 == 5'd0) ? 32'd0 : rf[A2];
endmodule

// 4. Immediate Extend (I-type, S-type, B-type)
module Extend (
    input  wire [31:7] instr_imm,
    input  wire [1:0]  ImmSrc,
    output reg  [31:0] ImmExt
);
    always @(*) begin
        case (ImmSrc)
            2'b00: ImmExt = {{20{instr_imm[31]}}, instr_imm[31:20]};                                         // I-type (lw, addi)
            2'b01: ImmExt = {{20{instr_imm[31]}}, instr_imm[31:25], instr_imm[11:7]};                      // S-type (sw)
            2'b10: ImmExt = {{19{instr_imm[31]}}, instr_imm[31], instr_imm[7], instr_imm[30:25], instr_imm[11:8], 1'b0}; // B-type (beq)
            default: ImmExt = 32'd0;
        endcase
    end
endmodule

// 5. Control Unit (Main Decoder + ALU Decoder + Branch PCSrc)
module Control_Unit (
    input  wire [6:0]  op,
    input  wire [2:0]  funct3,
    input  wire        funct7_5,
    input  wire        Zero,
    output wire        PCSrc,
    output wire        ResultSrc,
    output wire        MemWrite,
    output reg  [2:0]  ALUControl,
    output wire        ALUSrc,
    output wire [1:0]  ImmSrc,
    output wire        RegWrite
);
    reg       Branch;
    reg [1:0] ALUOp;
    reg [4:0] main_ctrl; // {RegWrite, ImmSrc[1:0], ALUSrc, MemWrite}
    reg       result_src_reg;

    always @(*) begin
        Branch         = 1'b0;
        ALUOp          = 2'b00;
        result_src_reg = 1'b0;
        main_ctrl      = 5'b00000;

        case (op)
            7'b0000011: begin // lw
                main_ctrl      = 5'b1_00_1_1;
                result_src_reg = 1'b1;
                ALUOp          = 2'b00;
            end
            7'b0100011: begin // sw
                main_ctrl      = 5'b0_01_1_1;
                ALUOp          = 2'b00;
            end
            7'b0110011: begin // R-type (add, sub, and, or, slt)
                main_ctrl      = 5'b1_00_0_0;
                ALUOp          = 2'b10;
            end
            7'b1100011: begin // beq
                main_ctrl      = 5'b0_10_0_0;
                Branch         = 1'b1;
                ALUOp          = 2'b01;
            end
            7'b0010011: begin // addi
                main_ctrl      = 5'b1_00_1_0;
                ALUOp          = 2'b10;
            end
            default: begin
                main_ctrl      = 5'b00000;
                result_src_reg = 1'b0;
                ALUOp          = 2'b00;
            end
        endcase
    end

    assign {RegWrite, ImmSrc, ALUSrc, MemWrite} = main_ctrl;
    assign ResultSrc = result_src_reg;
    assign PCSrc     = Branch & Zero;

    // ALU Decoder
    always @(*) begin
        case (ALUOp)
            2'b00: ALUControl = 3'b000; // add (lw/sw)
            2'b01: ALUControl = 3'b001; // sub (beq)
            2'b10: begin
                case (funct3)
                    3'b000: ALUControl = (op[5] && funct7_5) ? 3'b001 : 3'b000; // sub (R-type) vs add
                    3'b111: ALUControl = 3'b010; // and
                    3'b110: ALUControl = 3'b011; // or
                    3'b010: ALUControl = 3'b101; // slt
                    default: ALUControl = 3'b000;
                endcase
            end
            default: ALUControl = 3'b000;
        endcase
    end
endmodule

// 6. ALU
module ALU (
    input  wire [31:0] SrcA,
    input  wire [31:0] SrcB,
    input  wire [2:0]  ALUControl,
    output reg  [31:0] ALUResult,
    output wire        Zero
);
    always @(*) begin
        case (ALUControl)
            3'b000: ALUResult = SrcA + SrcB;
            3'b001: ALUResult = SrcA - SrcB;
            3'b010: ALUResult = SrcA & SrcB;
            3'b011: ALUResult = SrcA | SrcB;
            3'b101: ALUResult = ($signed(SrcA) < $signed(SrcB)) ? 32'd1 : 32'd0;
            default: ALUResult = 32'd0;
        endcase
    end

    assign Zero = (ALUResult == 32'd0);
endmodule

// 7. Data Memory (word-aligned, synchronous write, combinational read)
module Data_Memory (
    input  wire        clk,
    input  wire        WE,
    input  wire [31:0] A,
    input  wire [31:0] WD,
    output wire [31:0] RD
);
    reg [31:0] dmem [0:1023];

    always @(posedge clk) begin
        if (WE)
            dmem[A[11:2]] <= WD;
    end

    assign RD = dmem[A[11:2]];
endmodule

// 8. Top Module: Single-Cycle RISC-V Core
module riscv_single_cycle_top (
    input  wire        clk,
    input  wire        rst,
    output wire [31:0] PC_out,
    output wire [31:0] Result_out
);
    wire [31:0] PC, PCNext, PCPlus4, PCTarget;
    wire [31:0] Instr;
    wire [31:0] RD1, RD2, SrcB, ImmExt, ALUResult, ReadData, Result;
    wire        PCSrc, ResultSrc, MemWrite, ALUSrc, RegWrite, Zero;
    wire [1:0]  ImmSrc;
    wire [2:0]  ALUControl;

    // Fetch & PC update
    assign PCPlus4  = PC + 32'd4;
    assign PCTarget = PC + ImmExt;
    assign PCNext   = PCSrc ? PCTarget : PCPlus4;

    P_C u_pc (
        .clk     (clk),
        .rst     (rst),
        .PC_NEXT (PCNext),
        .PC      (PC)
    );

    Instr_Mem u_imem (
        .rst (rst),
        .A   (PC),
        .RD  (Instr)
    );

    // Decode & Control
    Control_Unit u_ctrl (
        .op         (Instr[6:0]),
        .funct3     (Instr[14:12]),
        .funct7_5   (Instr[30]),
        .Zero       (Zero),
        .PCSrc      (PCSrc),
        .ResultSrc  (ResultSrc),
        .MemWrite   (MemWrite),
        .ALUControl (ALUControl),
        .ALUSrc     (ALUSrc),
        .ImmSrc     (ImmSrc),
        .RegWrite   (RegWrite)
    );

    Reg_File u_rf (
        .clk (clk),
        .rst (rst),
        .WE3 (RegWrite),
        .A1  (Instr[19:15]),
        .A2  (Instr[24:20]),
        .A3  (Instr[11:7]),
        .WD3 (Result),
        .RD1 (RD1),
        .RD2 (RD2)
    );

    Extend u_ext (
        .instr_imm (Instr[31:7]),
        .ImmSrc    (ImmSrc),
        .ImmExt    (ImmExt)
    );

    // Execute
    assign SrcB = ALUSrc ? ImmExt : RD2;

    ALU u_alu (
        .SrcA       (RD1),
        .SrcB       (SrcB),
        .ALUControl (ALUControl),
        .ALUResult  (ALUResult),
        .Zero       (Zero)
    );

    // Memory & Writeback
    Data_Memory u_dmem (
        .clk (clk),
        .WE  (MemWrite),
        .A   (ALUResult),
        .WD  (RD2),
        .RD  (ReadData)
    );

    assign Result     = ResultSrc ? ReadData : ALUResult;
    assign PC_out     = PC;
    assign Result_out = Result;
endmodule
