library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity linear_top is
    generic (MAX_COLS : integer := 4 * COLS);
    port (
        clk : in std_logic;
        rst : in std_logic;
        start : in std_logic;
        done : out std_logic;

        first_row : in natural;
        row_count : in positive;
        in_cols, out_cols : in positive;
        input_id, weight_id, bias_id, output_id : in tensor_id_t;
        use_bias : in std_logic;
        q_scale : in std_logic;

        mem : out mem_req_t;
        mem_ack : in std_logic;
        mem_rdata : in data_t);
end linear_top;

architecture Behavioral of linear_top is
    type state_t is (IDLE, SET_TILE, LOAD_INPUT, MAC, NEXT_INPUT_TILE,
                     READ_BIAS, WRITE_OUTPUT, NEXT_OUTPUT, DONE_STATE);
    signal state : state_t := IDLE;

    type input_tile_t is array (0 to LINEAR_TILE - 1) of data_t;
    type acc_array_t is array (0 to LINEAR_OUT_TILE - 1) of signed(59 downto 0);
    signal input_tile : input_tile_t;
    signal acc : acc_array_t := (others => (others => '0'));

    signal row_index : natural := 0;
    signal in_base, out_base : integer range 0 to MAX_COLS - 1 := 0;
    signal in_count : integer range 1 to LINEAR_TILE := 1;
    signal out_count : integer range 1 to LINEAR_OUT_TILE := 1;
    signal k : integer range 0 to LINEAR_TILE - 1 := 0;
    signal n : integer range 0 to LINEAR_OUT_TILE - 1 := 0;
    signal bias : data_t := (others => '0');
    signal result : data_t;
begin

    process(all)
        variable value : signed(59 downto 0);
    begin
        value := acc(n) + shift_left(resize(bias, 60), FRAC_BITS);
        if q_scale = '1' then
            result <= sat_data(shift_right(value, FRAC_BITS + 3));
        else
            result <= sat_data(shift_right(value, FRAC_BITS));
        end if;
    end process;

    process(all)
    begin
        mem <= MEM_IDLE;
        case state is
            when LOAD_INPUT =>
                mem <= ('1', '0', input_id, row_index, in_base + k, (others => '0'));
            when MAC =>
                mem <= ('1', '0', weight_id, out_base + n, in_base + k, (others => '0'));
            when READ_BIAS =>
                mem <= ('1', '0', bias_id, 0, out_base + n, (others => '0'));
            when WRITE_OUTPUT =>
                mem <= ('1', '1', output_id, row_index, out_base + n, result);
            when others =>
                null;
        end case;
    end process;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= IDLE;
                done <= '0';
                row_index <= 0;
                in_base <= 0; out_base <= 0;
                k <= 0; n <= 0;
                bias <= (others => '0');
            else
                done <= '0';
                case state is
                    when IDLE =>
                        if start = '1' then
                            row_index <= first_row;
                            out_base <= 0;
                            state <= SET_TILE;
                        end if;

                    when SET_TILE =>
                        acc <= (others => (others => '0'));
                        in_base <= 0;
                        if in_cols < LINEAR_TILE then
                            in_count <= in_cols;
                        else
                            in_count <= LINEAR_TILE;
                        end if;
                        if out_cols - out_base < LINEAR_OUT_TILE then
                            out_count <= out_cols - out_base;
                        else
                            out_count <= LINEAR_OUT_TILE;
                        end if;
                        k <= 0; n <= 0;
                        state <= LOAD_INPUT;

                    when LOAD_INPUT =>
                        if mem_ack = '1' then
                            input_tile(k) <= mem_rdata;
                            if k = in_count - 1 then
                                k <= 0;
                                state <= MAC;
                            else
                                k <= k + 1;
                            end if;
                        end if;

                    when MAC =>
                        if mem_ack = '1' then
                            acc(n) <= acc(n) + resize(input_tile(k) * mem_rdata, 60);
                            if k = in_count - 1 then
                                k <= 0;
                                if n = out_count - 1 then
                                    n <= 0;
                                    state <= NEXT_INPUT_TILE;
                                else
                                    n <= n + 1;
                                end if;
                            else
                                k <= k + 1;
                            end if;
                        end if;

                    when NEXT_INPUT_TILE =>
                        if in_base + in_count = in_cols then
                            bias <= (others => '0');
                            if use_bias = '1' then
                                state <= READ_BIAS;
                            else
                                state <= WRITE_OUTPUT;
                            end if;
                        else
                            in_base <= in_base + in_count;
                            if in_cols - in_base - in_count < LINEAR_TILE then
                                in_count <= in_cols - in_base - in_count;
                            else
                                in_count <= LINEAR_TILE;
                            end if;
                            state <= LOAD_INPUT;
                        end if;

                    when READ_BIAS =>
                        if mem_ack = '1' then
                            bias <= mem_rdata;
                            state <= WRITE_OUTPUT;
                        end if;

                    when WRITE_OUTPUT =>
                        if mem_ack = '1' then
                            state <= NEXT_OUTPUT;
                        end if;

                    when NEXT_OUTPUT =>
                        if n = out_count - 1 then
                            if out_base + out_count = out_cols then
                                if row_index = first_row + row_count - 1 then
                                    state <= DONE_STATE;
                                else
                                    row_index <= row_index + 1;
                                    out_base <= 0;
                                    state <= SET_TILE;
                                end if;
                            else
                                out_base <= out_base + out_count;
                                state <= SET_TILE;
                            end if;
                        else
                            n <= n + 1;
                            if use_bias = '1' then
                                state <= READ_BIAS;
                            else
                                state <= WRITE_OUTPUT;
                            end if;
                        end if;

                    when DONE_STATE =>
                        done <= '1';
                        state <= IDLE;
                end case;
            end if;
        end if;
    end process;
end Behavioral;
