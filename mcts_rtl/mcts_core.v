`timescale 1ns/1ps

// ============================================================
// mcts_core.v -- Synthesizable MCTS core
//
// Same interface as mcts_behavioral, but:
//   * Multi-cycle simulation (one move per clock cycle)
//   * Winner detection as combinational wires
//   * All variables declared at module level
// ============================================================

module mcts_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,
    input  wire [17:0] board_in,
    input  wire [3:0]  max_iter,
    output reg  [3:0]  best,
    output reg         done
);

// ---- MCTS tree (max 8 nodes) ----
reg [17:0] nd_board  [0:7];
reg  [7:0] nd_visits [0:7];
reg  [7:0] nd_wins   [0:7];
reg  [3:0] nd_action [0:7];
reg        nd_ok     [0:7];
reg  [8:0] nd_tried;
reg  [2:0] nd_cnt;

// ---- 8-bit LFSR ----
reg [7:0] lfsr;
wire lfsr_fb = lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3];

// ---- FSM states ----
localparam [3:0]
    IDLE     = 0,
    INIT     = 1,
    SELECT   = 2,   // phase 1: selection
    EXPAND   = 3,   // phase 2: expansion
    SIM_STEP = 4,   // phase 3: one simulation move
    SIM_CHK  = 5,   // phase 3: check terminal
    BACKPROP = 6,   // phase 4: backpropagation
    FINISH   = 7,
    DONE_WIN = 8;   // immediate X win detected
reg [3:0] state;

// ---- Working registers ----
reg [3:0] iter;
reg [2:0] leaf, init_i;
reg [3:0] mv_exp;
reg [1:0] wynik;
reg       bp_step;
reg [17:0] sim_board;    // simulation board
reg        sim_player;   // current player (0=X, 1=O)
reg  [3:0] sim_steps;    // simulation step counter

// ============================================================
// Combinational: winner detection on sim_board
// ============================================================
wire [1:0] c0=sim_board[ 1: 0], c1=sim_board[ 3: 2], c2=sim_board[ 5: 4];
wire [1:0] c3=sim_board[ 7: 6], c4=sim_board[ 9: 8], c5=sim_board[11:10];
wire [1:0] c6=sim_board[13:12], c7=sim_board[15:14], c8=sim_board[17:16];

wire x_wins =
    (c0==1&&c1==1&&c2==1)||(c3==1&&c4==1&&c5==1)||(c6==1&&c7==1&&c8==1)||
    (c0==1&&c3==1&&c6==1)||(c1==1&&c4==1&&c7==1)||(c2==1&&c5==1&&c8==1)||
    (c0==1&&c4==1&&c8==1)||(c2==1&&c4==1&&c6==1);
wire o_wins =
    (c0==2&&c1==2&&c2==2)||(c3==2&&c4==2&&c5==2)||(c6==2&&c7==2&&c8==2)||
    (c0==2&&c3==2&&c6==2)||(c1==2&&c4==2&&c7==2)||(c2==2&&c5==2&&c8==2)||
    (c0==2&&c4==2&&c8==2)||(c2==2&&c4==2&&c6==2);
wire board_full = (c0!=0)&&(c1!=0)&&(c2!=0)&&(c3!=0)&&(c4!=0)&&
                  (c5!=0)&&(c6!=0)&&(c7!=0)&&(c8!=0);
wire terminal   = x_wins | o_wins | board_full;
wire [1:0] sim_result = x_wins ? 2'b01 : o_wins ? 2'b10 : 2'b11;

// ============================================================
// Combinational: pick next empty cell (LFSR-rotated scan)
// ============================================================
wire [2:0] rot = lfsr[2:0];  // rotation start point (0-7)

wire [8:0] sim_empty = {
    sim_board[17:16]==0, sim_board[15:14]==0, sim_board[13:12]==0,
    sim_board[11:10]==0, sim_board[ 9: 8]==0, sim_board[ 7: 6]==0,
    sim_board[ 5: 4]==0, sim_board[ 3: 2]==0, sim_board[ 1: 0]==0
};

// Scan 9 cells starting at rot (modulo 9)
wire [3:0] r0=(rot+0>=9)?rot-9:rot+0; wire [3:0] r1=(rot+1>=9)?rot-8:rot+1;
wire [3:0] r2=(rot+2>=9)?rot-7:rot+2; wire [3:0] r3=(rot+3>=9)?rot-6:rot+3;
wire [3:0] r4=(rot+4>=9)?rot-5:rot+4; wire [3:0] r5=(rot+5>=9)?rot-4:rot+5;
wire [3:0] r6=(rot+6>=9)?rot-3:rot+6; wire [3:0] r7=(rot+7>=9)?rot-2:rot+7;
wire [3:0] r8=(rot+8>=9)?rot-1:rot+8;

wire [3:0] sim_move =
    sim_empty[r0] ? r0 : sim_empty[r1] ? r1 : sim_empty[r2] ? r2 :
    sim_empty[r3] ? r3 : sim_empty[r4] ? r4 : sim_empty[r5] ? r5 :
    sim_empty[r6] ? r6 : sim_empty[r7] ? r7 : sim_empty[r8] ? r8 : 4'hF;

wire [1:0] sim_val = sim_player ? 2'b10 : 2'b01;

// ============================================================
// Combinational: board after sim_move applied to sim_board
// ============================================================
wire [17:0] next_sim =
    (sim_move==0)?{sim_board[17: 2],sim_val}              :
    (sim_move==1)?{sim_board[17: 4],sim_val,sim_board[ 1:0]}  :
    (sim_move==2)?{sim_board[17: 6],sim_val,sim_board[ 3:0]}  :
    (sim_move==3)?{sim_board[17: 8],sim_val,sim_board[ 5:0]}  :
    (sim_move==4)?{sim_board[17:10],sim_val,sim_board[ 7:0]}  :
    (sim_move==5)?{sim_board[17:12],sim_val,sim_board[ 9:0]}  :
    (sim_move==6)?{sim_board[17:14],sim_val,sim_board[11:0]}  :
    (sim_move==7)?{sim_board[17:16],sim_val,sim_board[13:0]}  :
    (sim_move==8)?{sim_val,sim_board[15:0]}                   :
    sim_board;

// ============================================================
// Combinational: root board after expansion move mv_exp (X plays)
// ============================================================
wire [17:0] exp_board =
    (mv_exp==0)?{nd_board[0][17: 2],2'b01}                    :
    (mv_exp==1)?{nd_board[0][17: 4],2'b01,nd_board[0][ 1:0]} :
    (mv_exp==2)?{nd_board[0][17: 6],2'b01,nd_board[0][ 3:0]} :
    (mv_exp==3)?{nd_board[0][17: 8],2'b01,nd_board[0][ 5:0]} :
    (mv_exp==4)?{nd_board[0][17:10],2'b01,nd_board[0][ 7:0]} :
    (mv_exp==5)?{nd_board[0][17:12],2'b01,nd_board[0][ 9:0]} :
    (mv_exp==6)?{nd_board[0][17:14],2'b01,nd_board[0][11:0]} :
    (mv_exp==7)?{nd_board[0][17:16],2'b01,nd_board[0][13:0]} :
    (mv_exp==8)?{2'b01,nd_board[0][15:0]}                    :
    nd_board[0];

// ============================================================
// Combinational: immediate X win detection on exp_board
// ============================================================
wire [1:0] xe0=exp_board[ 1: 0], xe1=exp_board[ 3: 2], xe2=exp_board[ 5: 4];
wire [1:0] xe3=exp_board[ 7: 6], xe4=exp_board[ 9: 8], xe5=exp_board[11:10];
wire [1:0] xe6=exp_board[13:12], xe7=exp_board[15:14], xe8=exp_board[17:16];
wire exp_x_wins =
    (xe0==1&&xe1==1&&xe2==1)||(xe3==1&&xe4==1&&xe5==1)||(xe6==1&&xe7==1&&xe8==1)||
    (xe0==1&&xe3==1&&xe6==1)||(xe1==1&&xe4==1&&xe7==1)||(xe2==1&&xe5==1&&xe8==1)||
    (xe0==1&&xe4==1&&xe8==1)||(xe2==1&&xe4==1&&xe6==1);

// ============================================================
// Combinational: untried moves from root
// ============================================================
wire [8:0] root_empty = {
    nd_board[0][17:16]==0, nd_board[0][15:14]==0, nd_board[0][13:12]==0,
    nd_board[0][11:10]==0, nd_board[0][ 9: 8]==0, nd_board[0][ 7: 6]==0,
    nd_board[0][ 5: 4]==0, nd_board[0][ 3: 2]==0, nd_board[0][ 1: 0]==0
};
wire [8:0] root_untried = root_empty & ~nd_tried;
wire has_untried = |root_untried;
wire [3:0] first_untried =
    root_untried[0]?4'd0: root_untried[1]?4'd1: root_untried[2]?4'd2:
    root_untried[3]?4'd3: root_untried[4]?4'd4: root_untried[5]?4'd5:
    root_untried[6]?4'd6: root_untried[7]?4'd7: root_untried[8]?4'd8: 4'hF;

// ============================================================
// FSM -- sequential logic
// ============================================================
integer n;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state <= IDLE; done <= 0; lfsr <= 8'hBE;
        nd_cnt <= 0; init_i <= 0;
    end else begin
        lfsr <= {lfsr[6:0], lfsr_fb};

        case (state)

        // ========================================================
        IDLE: begin
            done <= 0; init_i <= 0;
            if (start) state <= INIT;
        end

        // ========================================================
        // Init: 8 cycles, one node cleared per cycle
        // ========================================================
        INIT: begin
            nd_ok[init_i]     <= 0;
            nd_visits[init_i] <= 0;
            nd_wins[init_i]   <= 0;
            init_i <= init_i + 1;
            if (init_i == 3'd7) begin
                nd_board[0] <= board_in;
                nd_ok[0]    <= 1;
                nd_tried    <= 9'h000;
                nd_cnt      <= 1;
                iter        <= 0;
                state       <= SELECT;
            end
        end

        // ========================================================
        // Phase 1 -- SELECTION
        // ========================================================
        SELECT: begin
            if (has_untried && nd_cnt < 3'd7) begin
                mv_exp <= first_untried;
                state  <= EXPAND;
            end else begin
                // Pick child with fewest visits; tie-break: most wins
                begin : sel
                    reg [2:0] bn; reg [7:0] min_v, max_w;
                    bn = 1; min_v = 8'hFF; max_w = 0;
                    for (n = 1; n < 8; n = n + 1)
                        if (nd_ok[n])
                            if (nd_visits[n] < min_v ||
                               (nd_visits[n] == min_v && nd_wins[n] > max_w)) begin
                                min_v = nd_visits[n]; max_w = nd_wins[n]; bn = n[2:0];
                            end
                    leaf       <= bn;
                    sim_board  <= nd_board[bn];
                    sim_player <= 1;
                    sim_steps  <= 0;
                end
                state <= SIM_CHK;
            end
        end

        // ========================================================
        // Phase 2 -- EXPANSION
        // If move wins immediately -> DONE_WIN, skip simulation.
        // ========================================================
        EXPAND: begin
            if (exp_x_wins) begin
                // Immediate win -- no simulation needed
                best  <= mv_exp;
                state <= DONE_WIN;
            end else begin
                nd_board[nd_cnt]  <= exp_board;
                nd_ok[nd_cnt]     <= 1;
                nd_action[nd_cnt] <= mv_exp;
                nd_visits[nd_cnt] <= 0;
                nd_wins[nd_cnt]   <= 0;
                nd_tried[mv_exp]  <= 1;
                leaf   <= nd_cnt;
                nd_cnt <= nd_cnt + 1;
                sim_board  <= exp_board;
                sim_player <= 1;
                sim_steps  <= 0;
                state <= SIM_CHK;
            end
        end

        // ========================================================
        // Phase 3 -- SIMULATION (multi-cycle: 1 move per cycle)
        // ========================================================
        SIM_STEP: begin
            sim_board  <= next_sim;
            sim_player <= ~sim_player;
            sim_steps  <= sim_steps + 1;
            state      <= SIM_CHK;
        end

        SIM_CHK: begin
            if (terminal || sim_steps >= 4'd9) begin
                wynik   <= sim_result;
                bp_step <= 0;
                state   <= BACKPROP;
            end else
                state <= SIM_STEP;
        end

        // ========================================================
        // Phase 4 -- BACKPROPAGATION
        // ========================================================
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

        // ========================================================
        // FINISH -- pick child with best win rate
        // ========================================================
        FINISH: begin : fin
            reg [2:0] bn; reg [7:0] bw; reg [3:0] ba;
            bn=1; bw=0; ba=4'd4;
            for (n = 1; n < 8; n = n + 1)
                // Compare win rates without division:
                // nd_wins[n]/nd_visits[n] > bw/bv  <=>
                // nd_wins[n]*bv > bw*nd_visits[n]
                if (nd_ok[n])
                    if (nd_visits[n] > bw) begin
                        bw=nd_visits[n]; ba=nd_action[n];
                    end
            best <= ba;
            done <= 1;
            if (!start) state <= IDLE;
        end

        // ========================================================
        // DONE_WIN -- X wins immediately, wait for start to deassert
        // ========================================================
        DONE_WIN: begin
            done <= 1;
            if (!start) state <= IDLE;
        end

        default: state <= IDLE;
        endcase
    end
end

endmodule
