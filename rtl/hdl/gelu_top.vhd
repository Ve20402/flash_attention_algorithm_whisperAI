library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use IEEE.math_real.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity gelu_top is
    port (
        clk : in std_logic;
        rst : in std_logic;
        start : in std_logic;
        done : out std_logic;
        first_row : in natural;
        row_count : in positive;
        cols : in positive;
        input_id, output_id : in tensor_id_t;
        mem : out mem_req_t;
        mem_ack : in std_logic;
        mem_rdata : in data_t);
end gelu_top;

architecture Behavioral of gelu_top is
    constant GELU_N : integer := 513;
    type rom_t is array (0 to GELU_N - 1) of data_t;

    function init_rom return rom_t is
        variable t : rom_t;
        variable x, z, y : real;
    begin
        for i in 0 to GELU_N - 1 loop
            x := real(i) / 32.0 - 8.0;
            z := sqrt(2.0 / MATH_PI) * (x + 0.044715 * x * x * x);
            y := x / (1.0 + exp(-2.0 * z));
            t(i) := to_signed(integer(round(y * real(2**FRAC_BITS))), 24);
        end loop;
        return t;
    end function;

    constant GELU_ROM : rom_t := init_rom;
    type state_t is (IDLE, READ_INPUT, LOOKUP, INTERPOLATE, WRITE_OUTPUT, DONE_STATE);
    signal state : state_t := IDLE;
    signal row_index, col_index : natural := 0;
    signal x, result : data_t := (others => '0');
    signal y0, y1 : data_t := (others => '0');
    signal fraction : signed(13 downto 0) := (others => '0');
begin

    mem <= ('1', '0', input_id, row_index, col_index, (others => '0')) when state = READ_INPUT else
           ('1', '1', output_id, row_index, col_index, result) when state = WRITE_OUTPUT else
           MEM_IDLE;

    process(clk)
        variable offset : unsigned(23 downto 0);
        variable ix : integer;
        variable delta : signed(24 downto 0);
        variable prod : signed(38 downto 0);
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
                            state <= READ_INPUT;
                        end if;

                    when READ_INPUT =>
                        if mem_ack = '1' then
                            x <= mem_rdata;
                            state <= LOOKUP;
                        end if;

                    when LOOKUP =>
                        if x >= to_signed(8 * 2**FRAC_BITS, 24) then
                            result <= x;
                            state <= WRITE_OUTPUT;
                        elsif x <= to_signed(-8 * 2**FRAC_BITS, 24) then
                            result <= (others => '0');
                            state <= WRITE_OUTPUT;
                        else
                            offset := unsigned(x + to_signed(8 * 2**FRAC_BITS, 24));
                            ix := to_integer(shift_right(offset, 13));
                            fraction <= signed('0' & offset(12 downto 0));
                            y0 <= GELU_ROM(ix);
                            y1 <= GELU_ROM(ix + 1);
                            state <= INTERPOLATE;
                        end if;

                    when INTERPOLATE =>
                        delta := resize(y1, 25) - resize(y0, 25);
                        prod := delta * fraction;
                        result <= sat_data(resize(y0, 39) + shift_right(prod, 13));
                        state <= WRITE_OUTPUT;

                    when WRITE_OUTPUT =>
                        if mem_ack = '1' then
                            if col_index = cols - 1 then
                                col_index <= 0;
                                if row_index = first_row + row_count - 1 then
                                    state <= DONE_STATE;
                                else
                                    row_index <= row_index + 1;
                                    state <= READ_INPUT;
                                end if;
                            else
                                col_index <= col_index + 1;
                                state <= READ_INPUT;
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
