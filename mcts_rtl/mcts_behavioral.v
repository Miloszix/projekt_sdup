`timescale 1ns/1ps

// ============================================================
// mcts_behavioral.v -- Behavioral MCTS implementation
//
// Game: Tic-Tac-Toe (3x3)
// Board encoding board_in[17:0]:
//   Cell i = bits [2i+1 : 2i]   00=empty  01=X  10=O
//
//  0 | 1 | 2      board_in[1:0]   board_in[3:2]   board_in[5:4]
//  3 | 4 | 5      board_in[7:6]   board_in[9:8]   board_in[11:10]
//  6 | 7 | 8      board_in[13:12] board_in[15:14] board_in[17:16]
//
// Inputs:  clk, rst_n, start, board_in[17:0], max_iter[3:0]
// Outputs: best[3:0] = best cell (0-8), done
// ============================================================

module mcts_behavioral (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [17:0] board_in,
    input  wire [3:0]  max_iter,
    output reg  [3:0]  best,
    output reg         done
);

// ---- MCTS tree: max 8 nodes ----
// Node 0 = root, nodes 1-7 = root's children
reg [17:0] nd_board  [0:7];   // board state at each node
reg  [7:0] nd_visits [0:7];   // visit count
reg  [7:0] nd_wins   [0:7];   // X wins from this node
reg  [3:0] nd_action [0:7];   // move that led to this node
reg        nd_ok     [0:7];   // 1 = node is active
reg  [8:0] nd_tried;          // bitmap of moves tried from root
reg  [2:0] nd_cnt;            // current node count

// ---- 8-bit LFSR pseudo-random generator ----
reg [7:0] lfsr;
wire lfsr_fb = lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3];

// ---- FSM states ----
localparam [2:0]
    IDLE    = 0,
    INIT    = 1,
    SELECT  = 2,   // phase 1: selection
    EXPAND  = 3,   // phase 2: expansion
    SIM     = 4,   // phase 3: simulation
    BACKPROP= 5,   // phase 4: backpropagation
    FINISH  = 6,
    DONE_WIN= 7;   // immediate X win detected
reg [2:0] state;

// ---- Working registers ----
reg [3:0] iter;      // iteration counter
reg [2:0] leaf;      // node selected for simulation
reg [3:0] mv_exp;    // move selected for expansion
reg [1:0] wynik;     // simulation result: 01=X, 10=O, 11=draw
reg       bp_step;   // backprop step: 0=child, 1=root

// ---- Winner check function ----
// Returns: 01=X, 10=O, 11=draw, 00=ongoing
function [1:0] kto_wygral;
    input [17:0] b;
    reg [1:0] c [0:8];
    integer k;
    begin
        for (k = 0; k < 9; k = k + 1) c[k] = b[k*2 +: 2];
        kto_wygral = 2'b11;
        for (k = 0; k < 9; k = k + 1)
            if (c[k] == 0) kto_wygral = 2'b00;
        if (c[0]&&c[0]==c[1]&&c[1]==c[2]) kto_wygral = c[0];
        if (c[3]&&c[3]==c[4]&&c[4]==c[5]) kto_wygral = c[3];
        if (c[6]&&c[6]==c[7]&&c[7]==c[8]) kto_wygral = c[6];
        if (c[0]&&c[0]==c[3]&&c[3]==c[6]) kto_wygral = c[0];
        if (c[1]&&c[1]==c[4]&&c[4]==c[7]) kto_wygral = c[1];
        if (c[2]&&c[2]==c[5]&&c[5]==c[8]) kto_wygral = c[2];
        if (c[0]&&c[0]==c[4]&&c[4]==c[8]) kto_wygral = c[0];
        if (c[2]&&c[2]==c[4]&&c[4]==c[6]) kto_wygral = c[2];
    end
endfunction

integer i;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state <= IDLE; done <= 0; lfsr <= 8'hA5; nd_cnt <= 0;
    end else begin
        lfsr <= {lfsr[6:0], lfsr_fb};

        case (state)

        // ==========================================================
        IDLE: begin
            done <= 0;
            if (start) state <= INIT;
        end

        // ==========================================================
        // Init: clear tree, configure root node
        // ==========================================================
        INIT: begin
            for (i = 0; i < 8; i = i + 1) begin
                nd_ok[i] <= 0; nd_visits[i] <= 0; nd_wins[i] <= 0;
            end
            nd_board[0] <= board_in;
            nd_ok[0]    <= 1;
            nd_tried    <= 9'h000;
            nd_cnt      <= 1;
            iter        <= 0;
            state       <= SELECT;
        end

        // ==========================================================
        // Phase 1 -- SELECTION
        // Find untried move -> go to EXPAND
        // All moves tried -> pick best child by win rate
        // ==========================================================
        SELECT: begin : sel
            integer m, n;
            reg [3:0] mv; reg found;
            reg [2:0] bn; reg [7:0] bv;
            found = 0; mv = 0; bn = 1; bv = 0;

            for (m = 0; m < 9; m = m + 1)
                if (!found && !nd_tried[m] && nd_board[0][m*2 +: 2] == 2'b00)
                    begin found = 1; mv = m[3:0]; end

            if (found && nd_cnt < 3'd7) begin
                mv_exp <= mv;
                state  <= EXPAND;
            end else begin
                // Pick child with fewest visits; tie-break: most wins
                begin : pick
                    integer k; reg [7:0] min_v, max_w;
                    min_v = 8'hFF; max_w = 0;
                    for (k = 1; k < 8; k = k + 1)
                        if (nd_ok[k])
                            if (nd_visits[k] < min_v ||
                               (nd_visits[k] == min_v && nd_wins[k] > max_w)) begin
                                min_v = nd_visits[k]; max_w = nd_wins[k]; bn = k[2:0];
                            end
                end
                leaf  <= bn;
                state <= SIM;
            end
        end

        // ==========================================================
        // Phase 2 -- EXPANSION
        // Add new child for move mv_exp (X plays).
        // If move wins immediately -> DONE_WIN, skip simulation.
        // ==========================================================
        EXPAND: begin : exp
            reg [17:0] nb; reg [1:0] imm;
            nb  = nd_board[0];
            nb[mv_exp*2 +: 2] = 2'b01;       // X plays in cell mv_exp
            imm = kto_wygral(nb);             // check for immediate win

            if (imm == 2'b01) begin
                // Immediate win -- return result now, skip simulation
                best  <= mv_exp;
                state <= DONE_WIN;
            end else begin
                nd_board[nd_cnt]  <= nb;
                nd_ok[nd_cnt]     <= 1;
                nd_action[nd_cnt] <= mv_exp;
                nd_visits[nd_cnt] <= 0;
                nd_wins[nd_cnt]   <= 0;
                nd_tried[mv_exp]  <= 1;
                leaf   <= nd_cnt;
                nd_cnt <= nd_cnt + 1;
                state  <= SIM;
            end
        end

        // ==========================================================
        // Phase 3 -- SIMULATION (random rollout, single cycle)
        // ==========================================================
        SIM: begin : sim
            reg [17:0] b; reg plr; reg [1:0] w;
            integer s, e; reg moved; reg [3:0] sp;
            b   = nd_board[leaf];
            plr = 1;              // O moves next (X already placed)
            w   = kto_wygral(b);
            for (s = 0; s < 9; s = s + 1) begin
                if (w == 2'b00) begin
                    sp = lfsr[3:0]; moved = 0;
                    for (e = 0; e < 9; e = e + 1)
                        if (!moved && b[((sp+e) % 9)*2 +: 2] == 2'b00) begin
                            b[((sp+e) % 9)*2 +: 2] = plr ? 2'b10 : 2'b01;
                            plr = ~plr; moved = 1;
                        end
                    w = kto_wygral(b);
                end
            end
            wynik   <= w;
            bp_step <= 0;
            state   <= BACKPROP;
        end

        // ==========================================================
        // Phase 4 -- BACKPROPAGATION
        // step 0: update leaf node
        // step 1: update root, check iteration limit
        // ==========================================================
        BACKPROP: begin
            if (!bp_step) begin
                nd_visits[leaf] <= nd_visits[leaf] + 1;
                if (wynik == 2'b01) nd_wins[leaf] <= nd_wins[leaf] + 1;
                bp_step <= 1;
            end else begin
                nd_visits[0] <= nd_visits[0] + 1;
                iter <= iter + 1;
                state <= (iter+1 >= max_iter || nd_cnt >= 3'd7) ? FINISH : SELECT;
            end
        end

        // ==========================================================
        // FINISH -- pick child with best win rate
        // Compare without division: nd_wins[n]*bn_v > bw*nd_visits[n]
        // ==========================================================
        FINISH: begin : fin
            integer n; reg [7:0] bw, bn_v; reg [3:0] ba;
            bw = 0; bn_v = 1; ba = 4'd4;
            for (n = 1; n < 8; n = n + 1)
                if (nd_ok[n] && nd_visits[n] > 0 &&
                    nd_wins[n] * bn_v > bw * nd_visits[n]) begin
                    bw = nd_wins[n]; bn_v = nd_visits[n]; ba = nd_action[n];
                end
            best <= ba;
            done <= 1;
            if (!start) state <= IDLE;
        end

        // ==========================================================
        // DONE_WIN -- X wins immediately, wait for start to deassert
        // ==========================================================
        DONE_WIN: begin
            done <= 1;
            if (!start) state <= IDLE;
        end

        default: state <= IDLE;
        endcase
    end
end

endmodule
