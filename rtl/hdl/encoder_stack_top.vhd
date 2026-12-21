library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity encoder_stack_top is
    generic (
        LAYERS_G : positive := 6;
        ROWS_G : positive := ROWS;
        HEADS : positive := NUM_HEADS;
        TILE_ROWS : positive := B;
        KV_ROWS : positive := BC);
    port (
        clk : in std_logic;
        rst : in std_logic;
        run : in std_logic;
        all_done : out std_logic;
        output_tensor : out tensor_id_t;

        mem_req : out std_logic;
        mem_we : out std_logic;
        mem_layer : out natural;
        mem_tensor : out tensor_id_t;
        mem_row : out natural;
        mem_col : out natural;
        mem_wdata : out data_t;
        mem_ack : in std_logic;
        mem_rdata : in data_t);
end encoder_stack_top;

architecture Behavioral of encoder_stack_top is
    type state_t is (IDLE, START_LAYER, WAIT_LAYER, DONE_STATE);
    signal state : state_t := IDLE;

    signal layer_index : integer range 0 to LAYERS_G - 1 := 0;
    signal run_d : std_logic := '0';
    signal encoder_run, encoder_done : std_logic;
    signal encoder_tensor : tensor_id_t;
begin

    encoder : entity work.encoder_top
        generic map (ROWS_G => ROWS_G, HEADS => HEADS,
                     TILE_ROWS => TILE_ROWS, KV_ROWS => KV_ROWS)
        port map (clk => clk, rst => rst,
                  run => encoder_run, all_done => encoder_done,
                  mem_req => mem_req, mem_we => mem_we,
                  mem_tensor => encoder_tensor, mem_row => mem_row, mem_col => mem_col,
                  mem_wdata => mem_wdata, mem_ack => mem_ack, mem_rdata => mem_rdata);

    encoder_run <= '1' when state = START_LAYER else '0';

    mem_layer <= layer_index when encoder_tensor >= ID_LN1_W else 0;

    mem_tensor <= ID_Y when layer_index mod 2 = 1 and encoder_tensor = ID_X else
                  ID_X when layer_index mod 2 = 1 and encoder_tensor = ID_Y else
                  encoder_tensor;

    output_tensor <= ID_X when LAYERS_G mod 2 = 0 else ID_Y;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= IDLE;
                layer_index <= 0;
                run_d <= '0';
                all_done <= '0';
            else
                run_d <= run;
                case state is
                    when IDLE =>
                        if run = '1' and run_d = '0' then
                            layer_index <= 0;
                            all_done <= '0';
                            state <= START_LAYER;
                        end if;

                    when START_LAYER =>
                        state <= WAIT_LAYER;

                    when WAIT_LAYER =>
                        if encoder_done = '1' then
                            if layer_index = LAYERS_G - 1 then
                                state <= DONE_STATE;
                            else
                                layer_index <= layer_index + 1;
                                state <= START_LAYER;
                            end if;
                        end if;

                    when DONE_STATE =>
                        all_done <= '1';
                        state <= IDLE;
                end case;
            end if;
        end if;
    end process;
end Behavioral;
