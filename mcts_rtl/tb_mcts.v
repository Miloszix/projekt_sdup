`timescale 1ns/1ps

// ============================================================
// tb_mcts.v -- Testbench for MCTS modules
//
// Tests both modules on several board positions.
//
// HOW TO RUN IN VIVADO:
//   1. Project Manager -> Add Sources -> add tb_mcts.v as Simulation Source
//   2. Right-click tb_mcts in Sources panel -> Set as Top (sim_1)
//   3. Run Simulation -> Run Behavioral Simulation
//   4. In TCL Console: run all
// ============================================================

module tb_mcts;

// ---- 100 MHz clock (10 ns period) ----
reg clk = 0;
always #5 clk = ~clk;

// ---- Behavioral module signals ----
reg        rst_beh = 0, start_beh = 0;
reg [17:0] board_beh = 0;
reg  [3:0] iter_beh  = 0;
wire [3:0] best_beh;
wire       done_beh;

// ---- Synthesizable module signals ----
reg        rst_core = 0, start_core = 0;
reg [17:0] board_core = 0;
reg  [3:0] iter_core  = 0;
wire [3:0] best_core;
wire       done_core;

// ---- Instances ----
mcts_behavioral u_beh (
    .clk(clk), .rst_n(rst_beh), .start(start_beh),
    .board_in(board_beh), .max_iter(iter_beh),
    .best(best_beh), .done(done_beh)
);

mcts_core u_core (
    .clk(clk), .rst_n(rst_core), .start(start_core),
    .board_in(board_core), .max_iter(iter_core),
    .best(best_core), .done(done_core)
);

// ---- Print board helper ----
task print_board;
    input [17:0] b;
    reg [1:0] c [0:8];
    integer r, k;
    begin
        c[0]=b[1:0]; c[1]=b[3:2];   c[2]=b[5:4];
        c[3]=b[7:6]; c[4]=b[9:8];   c[5]=b[11:10];
        c[6]=b[13:12]; c[7]=b[15:14]; c[8]=b[17:16];
        for (r = 0; r < 3; r = r + 1) begin
            $write("  ");
            for (k = 0; k < 3; k = k + 1) begin
                case (c[r*3+k])
                    0: $write(".");
                    1: $write("X");
                    2: $write("O");
                endcase
                if (k < 2) $write("|");
            end
            $display("");
            if (r < 2) $display("  -+-+-");
        end
    end
endtask

// ---- Wait up to max_cycles for done ----
integer cnt;

task wait_done;
    input is_beh;
    input [31:0] max_cycles;
    begin
        cnt = 0;
        if (is_beh)
            while (!done_beh && cnt < max_cycles) begin @(posedge clk); cnt=cnt+1; end
        else
            while (!done_core && cnt < max_cycles) begin @(posedge clk); cnt=cnt+1; end
    end
endtask

// ---- Test sequence ----
initial begin
    $display("");
    $display("============================================================");
    $display("  MCTS Testbench - Tic-Tac-Toe");
    $display("============================================================");

    // ==============================================================
    // TEST 1: Empty board, X starts (behavioral)
    // ==============================================================
    $display("");
    $display("--- TEST 1: Empty board (behavioral) ---");

    rst_beh=0; start_beh=0; board_beh=18'h00000; iter_beh=4'd10;
    repeat(5) @(posedge clk);
    #1 rst_beh=1;
    repeat(3) @(posedge clk);
    #1 start_beh=1;
    @(posedge clk); #1 start_beh=0;

    wait_done(1, 50000);

    if (done_beh) begin
        $display("  Result: best cell = %0d  (after %0d cycles)", best_beh, cnt);
        if (board_beh[best_beh*2 +: 2] == 2'b00)
            $display("  [PASS] Cell %0d is empty.", best_beh);
        else
            $display("  [FAIL] Cell %0d is occupied!", best_beh);
    end else
        $display("  [TIMEOUT] Module did not finish in time!");

    // ==============================================================
    // TEST 2: Empty board, X starts (synthesizable)
    // ==============================================================
    $display("");
    $display("--- TEST 2: Empty board (synthesizable) ---");

    rst_core=0; start_core=0; board_core=18'h00000; iter_core=4'd15;
    repeat(5) @(posedge clk);
    #1 rst_core=1;
    repeat(3) @(posedge clk);
    #1 start_core=1;
    @(posedge clk); #1 start_core=0;

    wait_done(0, 50000);

    if (done_core) begin
        $display("  Result: best cell = %0d  (after %0d cycles)", best_core, cnt);
        if (board_core[best_core*2 +: 2] == 2'b00)
            $display("  [PASS] Cell %0d is empty.", best_core);
        else
            $display("  [FAIL] Cell %0d is occupied!", best_core);
    end else
        $display("  [TIMEOUT] Module did not finish in time!");

    // ==============================================================
    // TEST 3: X can win by playing cell 6 (behavioral)
    //   X | . | .
    //   X | O | .
    //   ? | O | .     expected move: 6
    // ==============================================================
    $display("");
    $display("--- TEST 3: X wins by playing cell 6 (behavioral) ---");

    rst_beh=0; start_beh=0;
    board_beh = {2'b01, 2'b10, 2'b00,   // cells 8,7,6
                 2'b10, 2'b10, 2'b01,   // cells 5,4,3
                 2'b00, 2'b00, 2'b01};  // cells 2,1,0
    iter_beh = 4'd15;
    repeat(5) @(posedge clk);
    #1 rst_beh=1;
    repeat(3) @(posedge clk);
    print_board(board_beh);
    #1 start_beh=1;
    @(posedge clk); #1 start_beh=0;

    wait_done(1, 50000);

    if (done_beh) begin
        $display("  Result: cell = %0d  (expected: 6)", best_beh);
        if (best_beh == 4'd6)
            $display("  [PASS] Winning move found!");
        else
            $display("  [WARN] Expected 6, got %0d", best_beh);
    end else
        $display("  [TIMEOUT]");

    // ==============================================================
    $display("");
    $display("============================================================");
    $display("  Simulation complete.");
    $display("============================================================");
    $finish;
end

// Global timeout
initial begin
    #1_000_000;
    $display("[GLOBAL TIMEOUT]");
    $finish;
end

endmodule
