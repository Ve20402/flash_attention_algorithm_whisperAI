library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity encoder_top is
    generic (
        ROWS_G : positive := ROWS;
        HEADS : positive := NUM_HEADS;
        TILE_ROWS : positive := B;
        KV_ROWS : positive := BC);
    port (
        clk : in std_logic;
        rst : in std_logic;
        run : in std_logic;
        all_done : out std_logic;

        mem_req : out std_logic;
        mem_we : out std_logic;
        mem_tensor : out tensor_id_t;
        mem_row : out natural;
        mem_col : out natural;
        mem_wdata : out data_t;
        mem_ack : in std_logic;
        mem_rdata : in data_t);
end encoder_top;

architecture Behavioral of encoder_top is
    constant COLS_G : integer := HEADS * HEAD_DIM;
    constant FF_COLS : integer := 4 * COLS_G;

    type stage_t is (LN1, PROJ_Q, PROJ_K, PROJ_V, ATTENTION, PROJ_OUT,
                     RESIDUAL1, LN2, FC1, GELU, FC2, RESIDUAL2);
    signal stage : stage_t := LN1;

    type state_t is (IDLE, SET_TILE, START_TILE, WAIT_TILE, NEXT_TILE,
                     FA_WAIT_Q, FA_READ_Q, FA_Q_ACK, FA_WAIT_KV,
                     FA_READ_K, FA_READ_V, FA_KV_ACK, FA_WAIT_Y,
                     FA_Y_ADDR, FA_Y_WRITE, FA_Y_ACK, FA_WAIT_DONE, DONE_STATE);
    signal state : state_t := IDLE;

    signal first_row : natural := 0;
    signal row_count : positive := 1;
    signal run_d : std_logic := '0';

    signal linear_start, linear_done : std_logic;
    signal ln_start, ln_done : std_logic;
    signal gelu_start, gelu_done : std_logic;
    signal res_start, res_done : std_logic;
    signal linear_mem, ln_mem, gelu_mem, res_mem, fa_mem, selected_mem : mem_req_t;

    signal linear_in, linear_out : positive := COLS_G;
    signal linear_input_id, linear_weight_id, linear_bias_id, linear_output_id : tensor_id_t;
    signal use_bias, q_scale : std_logic;
    signal ln_input_id, ln_weight_id, ln_bias_id, ln_output_id : tensor_id_t;
    signal res_a_id, res_b_id, res_output_id : tensor_id_t;

    signal fa_start, fa_done : std_logic;
    signal q_req, q_ack, kv_req, kv_ack, y_req, y_ack : std_logic;
    signal fa_r_last : unsigned(4 downto 0);
    signal fa_c_last : unsigned(5 downto 0);
    signal last_block : std_logic;
    signal q_we, k_we, v_we, dbg_en : std_logic;
    signal q_addr, dbg_addr : std_logic_vector(10 downto 0);
    signal kv_addr : std_logic_vector(11 downto 0);
    signal o_data : std_logic_vector(47 downto 0);

    signal head_index : integer range 0 to HEADS - 1 := 0;
    signal q_row : integer range 0 to TILE_ROWS - 1 := 0;
    signal kv_row : integer range 0 to KV_ROWS - 1 := 0;
    signal dim_index : integer range 0 to HEAD_DIM - 1 := 0;
    signal kv_first : natural := 0;
    signal kv_count : integer range 1 to KV_ROWS := 1;
begin

    assert HEADS <= NUM_HEADS report "HEADS mora biti od 1 do 8" severity failure;
    assert TILE_ROWS <= B report "TILE_ROWS mora biti od 1 do 32" severity failure;
    assert KV_ROWS <= BC report "KV_ROWS mora biti od 1 do 64" severity failure;

    linear : entity work.linear_top
        generic map (MAX_COLS => FF_COLS)
        port map (clk => clk, rst => rst, start => linear_start, done => linear_done,
                  first_row => first_row, row_count => row_count,
                  in_cols => linear_in, out_cols => linear_out,
                  input_id => linear_input_id, weight_id => linear_weight_id,
                  bias_id => linear_bias_id, output_id => linear_output_id,
                  use_bias => use_bias, q_scale => q_scale,
                  mem => linear_mem, mem_ack => mem_ack, mem_rdata => mem_rdata);

    ln : entity work.layer_norm_top
        generic map (COLS_G => COLS_G)
        port map (clk => clk, rst => rst, start => ln_start, done => ln_done,
                  first_row => first_row, row_count => row_count,
                  input_id => ln_input_id, weight_id => ln_weight_id,
                  bias_id => ln_bias_id, output_id => ln_output_id,
                  mem => ln_mem, mem_ack => mem_ack, mem_rdata => mem_rdata);

    gelu_block : entity work.gelu_top
        port map (clk => clk, rst => rst, start => gelu_start, done => gelu_done,
                  first_row => first_row, row_count => row_count, cols => FF_COLS,
                  input_id => ID_FF1, output_id => ID_FF1,
                  mem => gelu_mem, mem_ack => mem_ack, mem_rdata => mem_rdata);

    residual : entity work.residual_top
        port map (clk => clk, rst => rst, start => res_start, done => res_done,
                  first_row => first_row, row_count => row_count, cols => COLS_G,
                  input_a_id => res_a_id, input_b_id => res_b_id, output_id => res_output_id,
                  mem => res_mem, mem_ack => mem_ack, mem_rdata => mem_rdata);

    attention_core : entity work.top_qkt_v2
        generic map (HEADS => HEADS)
        port map (clk => clk, rst => rst, start => fa_start, done => fa_done,
                  q_req => q_req, q_ack => q_ack, kv_req => kv_req, kv_ack => kv_ack,
                  y_req => y_req, y_ack => y_ack, last_block => last_block,
                  r_last => fa_r_last, c_last => fa_c_last,
                  q_wr_en => q_we, q_wr_addr => q_addr, q_wr_data => std_logic_vector(mem_rdata),
                  k_wr_en => k_we, k_wr_addr => kv_addr, k_wr_data => std_logic_vector(mem_rdata),
                  v_wr_en => v_we, v_wr_addr => kv_addr, v_wr_data => std_logic_vector(mem_rdata),
                  kv_wr_buf => '0', kv_rd_buf => '0',
                  dbg_en => dbg_en, dbg_addr => dbg_addr, o_data => o_data);

    process(all)
    begin
        linear_in <= COLS_G;
        linear_out <= COLS_G;
        linear_input_id <= ID_LN1;
        linear_weight_id <= ID_Q_W;
        linear_bias_id <= ID_Q_B;
        linear_output_id <= ID_Q;
        use_bias <= '1';
        q_scale <= '0';
        case stage is
            when PROJ_Q =>
                q_scale <= '1';
            when PROJ_K =>
                linear_weight_id <= ID_K_W;
                linear_output_id <= ID_K;
                use_bias <= '0';
            when PROJ_V =>
                linear_weight_id <= ID_V_W;
                linear_bias_id <= ID_V_B;
                linear_output_id <= ID_V;
            when PROJ_OUT =>
                linear_input_id <= ID_ATTN;
                linear_weight_id <= ID_OUT_W;
                linear_bias_id <= ID_OUT_B;
                linear_output_id <= ID_PROJ;
            when FC1 =>
                linear_out <= FF_COLS;
                linear_input_id <= ID_LN2;
                linear_weight_id <= ID_FC1_W;
                linear_bias_id <= ID_FC1_B;
                linear_output_id <= ID_FF1;
            when FC2 =>
                linear_in <= FF_COLS;
                linear_input_id <= ID_FF1;
                linear_weight_id <= ID_FC2_W;
                linear_bias_id <= ID_FC2_B;
                linear_output_id <= ID_FF2;
            when others =>
                null;
        end case;
    end process;

    ln_input_id <= ID_RES1 when stage = LN2 else ID_X;
    ln_weight_id <= ID_LN2_W when stage = LN2 else ID_LN1_W;
    ln_bias_id <= ID_LN2_B when stage = LN2 else ID_LN1_B;
    ln_output_id <= ID_LN2 when stage = LN2 else ID_LN1;
    res_a_id <= ID_RES1 when stage = RESIDUAL2 else ID_X;
    res_b_id <= ID_FF2 when stage = RESIDUAL2 else ID_PROJ;
    res_output_id <= ID_Y when stage = RESIDUAL2 else ID_RES1;

    linear_start <= '1' when state = START_TILE and
                    (stage = PROJ_Q or stage = PROJ_K or stage = PROJ_V or
                     stage = PROJ_OUT or stage = FC1 or stage = FC2) else '0';
    ln_start <= '1' when state = START_TILE and (stage = LN1 or stage = LN2) else '0';
    gelu_start <= '1' when state = START_TILE and stage = GELU else '0';
    res_start <= '1' when state = START_TILE and (stage = RESIDUAL1 or stage = RESIDUAL2) else '0';
    fa_start <= '1' when state = START_TILE and stage = ATTENTION else '0';

    with stage select selected_mem <=
        linear_mem when PROJ_Q | PROJ_K | PROJ_V | PROJ_OUT | FC1 | FC2,
        ln_mem when LN1 | LN2,
        gelu_mem when GELU,
        res_mem when RESIDUAL1 | RESIDUAL2,
        fa_mem when ATTENTION;

    mem_req <= selected_mem.req;
    mem_we <= selected_mem.we;
    mem_tensor <= selected_mem.tensor;
    mem_row <= selected_mem.row;
    mem_col <= selected_mem.col;
    mem_wdata <= selected_mem.wdata;

    fa_r_last <= to_unsigned(row_count - 1, 5);
    fa_c_last <= to_unsigned(kv_count - 1, 6);
    last_block <= '1' when kv_first + kv_count = ROWS_G else '0';
    q_ack <= '1' when state = FA_Q_ACK else '0';
    kv_ack <= '1' when state = FA_KV_ACK else '0';
    y_ack <= '1' when state = FA_Y_ACK else '0';

    q_addr <= std_logic_vector(to_unsigned(q_row, 5) & to_unsigned(dim_index, 6));
    kv_addr <= std_logic_vector(to_unsigned(kv_row, 6) & to_unsigned(dim_index, 6));
    dbg_addr <= q_addr;
    q_we <= mem_ack when state = FA_READ_Q else '0';
    k_we <= mem_ack when state = FA_READ_K else '0';
    v_we <= mem_ack when state = FA_READ_V else '0';
    dbg_en <= '1' when state = FA_Y_ADDR or state = FA_Y_WRITE else '0';

    process(all)
    begin
        fa_mem <= MEM_IDLE;
        case state is
            when FA_READ_Q =>
                fa_mem <= ('1', '0', ID_Q, first_row + q_row, head_index * HEAD_DIM + dim_index, (others => '0'));
            when FA_READ_K =>
                fa_mem <= ('1', '0', ID_K, kv_first + kv_row, head_index * HEAD_DIM + dim_index, (others => '0'));
            when FA_READ_V =>
                fa_mem <= ('1', '0', ID_V, kv_first + kv_row, head_index * HEAD_DIM + dim_index, (others => '0'));
            when FA_Y_WRITE =>
                fa_mem <= ('1', '1', ID_ATTN, first_row + q_row, head_index * HEAD_DIM + dim_index,
                            sat_data(shift_right(signed(o_data), 16)));
            when others =>
                null;
        end case;
    end process;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= IDLE;
                stage <= LN1;
                first_row <= 0;
                row_count <= 1;
                run_d <= '0';
                all_done <= '0';
                head_index <= 0;
                q_row <= 0; kv_row <= 0; dim_index <= 0;
                kv_first <= 0; kv_count <= 1;
            else
                run_d <= run;
                case state is
                    when IDLE =>
                        if run = '1' and run_d = '0' then
                            all_done <= '0';
                            stage <= LN1;
                            first_row <= 0;
                            state <= SET_TILE;
                        end if;

                    when SET_TILE =>
                        if ROWS_G - first_row < TILE_ROWS then
                            row_count <= ROWS_G - first_row;
                        else
                            row_count <= TILE_ROWS;
                        end if;
                        head_index <= 0;
                        state <= START_TILE;

                    when START_TILE =>
                        if stage = ATTENTION then
                            state <= FA_WAIT_Q;
                        else
                            state <= WAIT_TILE;
                        end if;

                    when WAIT_TILE =>
                        if linear_done = '1' or ln_done = '1' or gelu_done = '1' or res_done = '1' then
                            state <= NEXT_TILE;
                        end if;

                    when NEXT_TILE =>
                        if first_row + row_count = ROWS_G then
                            first_row <= 0;
                            if stage = RESIDUAL2 then
                                state <= DONE_STATE;
                            else
                                stage <= stage_t'succ(stage);
                                state <= SET_TILE;
                            end if;
                        else
                            first_row <= first_row + row_count;
                            state <= SET_TILE;
                        end if;

                    when FA_WAIT_Q =>
                        if q_req = '1' then
                            q_row <= 0; dim_index <= 0;
                            kv_first <= 0;
                            state <= FA_READ_Q;
                        end if;

                    when FA_READ_Q =>
                        if mem_ack = '1' then
                            if dim_index = HEAD_DIM - 1 then
                                dim_index <= 0;
                                if q_row = row_count - 1 then
                                    q_row <= 0;
                                    state <= FA_Q_ACK;
                                else
                                    q_row <= q_row + 1;
                                end if;
                            else
                                dim_index <= dim_index + 1;
                            end if;
                        end if;

                    when FA_Q_ACK =>
                        state <= FA_WAIT_KV;

                    when FA_WAIT_KV =>
                        if kv_req = '1' then
                            if ROWS_G - kv_first < KV_ROWS then
                                kv_count <= ROWS_G - kv_first;
                            else
                                kv_count <= KV_ROWS;
                            end if;
                            kv_row <= 0; dim_index <= 0;
                            state <= FA_READ_K;
                        end if;

                    when FA_READ_K =>
                        if mem_ack = '1' then
                            if dim_index = HEAD_DIM - 1 then
                                dim_index <= 0;
                                if kv_row = kv_count - 1 then
                                    kv_row <= 0;
                                    state <= FA_READ_V;
                                else
                                    kv_row <= kv_row + 1;
                                end if;
                            else
                                dim_index <= dim_index + 1;
                            end if;
                        end if;

                    when FA_READ_V =>
                        if mem_ack = '1' then
                            if dim_index = HEAD_DIM - 1 then
                                dim_index <= 0;
                                if kv_row = kv_count - 1 then
                                    kv_row <= 0;
                                    state <= FA_KV_ACK;
                                else
                                    kv_row <= kv_row + 1;
                                end if;
                            else
                                dim_index <= dim_index + 1;
                            end if;
                        end if;

                    when FA_KV_ACK =>
                        if last_block = '1' then
                            state <= FA_WAIT_Y;
                        else
                            kv_first <= kv_first + kv_count;
                            state <= FA_WAIT_KV;
                        end if;

                    when FA_WAIT_Y =>
                        if y_req = '1' then
                            q_row <= 0; dim_index <= 0;
                            state <= FA_Y_ADDR;
                        end if;

                    when FA_Y_ADDR =>
                        state <= FA_Y_WRITE;

                    when FA_Y_WRITE =>
                        if mem_ack = '1' then
                            if dim_index = HEAD_DIM - 1 then
                                dim_index <= 0;
                                if q_row = row_count - 1 then
                                    q_row <= 0;
                                    state <= FA_Y_ACK;
                                else
                                    q_row <= q_row + 1;
                                    state <= FA_Y_ADDR;
                                end if;
                            else
                                dim_index <= dim_index + 1;
                                state <= FA_Y_ADDR;
                            end if;
                        end if;

                    when FA_Y_ACK =>
                        if head_index = HEADS - 1 then
                            state <= FA_WAIT_DONE;
                        else
                            head_index <= head_index + 1;
                            state <= FA_WAIT_Q;
                        end if;

                    when FA_WAIT_DONE =>
                        if fa_done = '1' then
                            state <= NEXT_TILE;
                        end if;

                    when DONE_STATE =>
                        all_done <= '1';
                        state <= IDLE;
                end case;
            end if;
        end if;
    end process;
end Behavioral;
