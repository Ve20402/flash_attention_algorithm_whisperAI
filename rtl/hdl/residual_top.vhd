library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity residual_top is
    port (
        clk : in std_logic;
        rst : in std_logic;
        start : in std_logic;
        done : out std_logic;
        first_row : in natural;
        row_count : in positive;
        cols : in positive;
        input_a_id, input_b_id, output_id : in tensor_id_t;
        mem : out mem_req_t;
        mem_ack : in std_logic;
        mem_rdata : in data_t);
end residual_top;

architecture Behavioral of residual_top is
    type state_t is (IDLE, READ_A, READ_B, WRITE_OUTPUT, DONE_STATE);
    signal state : state_t := IDLE;
    signal row_index, col_index : natural := 0;
    signal a, result : data_t := (others => '0');
begin

    mem <= ('1', '0', input_a_id, row_index, col_index, (others => '0')) when state = READ_A else
           ('1', '0', input_b_id, row_index, col_index, (others => '0')) when state = READ_B else
           ('1', '1', output_id, row_index, col_index, result) when state = WRITE_OUTPUT else
           MEM_IDLE;

    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= IDLE;
                done <= '0';
                row_index <= 0; col_index <= 0;
            else
                done <= '0';
                case state is
                    when IDLE =>
                        if start = '1' then
                            row_index <= first_row;
                            col_index <= 0;
                            state <= READ_A;
                        end if;

                    when READ_A =>
                        if mem_ack = '1' then
                            a <= mem_rdata;
                            state <= READ_B;
                        end if;

                    when READ_B =>
                        if mem_ack = '1' then
                            result <= sat_data(resize(a, 25) + resize(mem_rdata, 25));
                            state <= WRITE_OUTPUT;
                        end if;

                    when WRITE_OUTPUT =>
                        if mem_ack = '1' then
                            if col_index = cols - 1 then
                                col_index <= 0;
                                if row_index = first_row + row_count - 1 then
                                    state <= DONE_STATE;
                                else
                                    row_index <= row_index + 1;
                                    state <= READ_A;
                                end if;
                            else
                                col_index <= col_index + 1;
                                state <= READ_A;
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
