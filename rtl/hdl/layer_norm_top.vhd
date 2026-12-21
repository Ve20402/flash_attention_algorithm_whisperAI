library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity layer_norm_top is
    generic (COLS_G : positive := COLS);
    port (
        clk : in std_logic;
        rst : in std_logic;
        start : in std_logic;
        done : out std_logic;
        first_row : in natural;
        row_count : in positive;
        input_id, weight_id, bias_id, output_id : in tensor_id_t;
        mem : out mem_req_t;
        mem_ack : in std_logic;
        mem_rdata : in data_t);
end layer_norm_top;

architecture Behavioral of layer_norm_top is
    constant EPSILON : unsigned(59 downto 0) := to_unsigned(687195, 60);
    type state_t is (IDLE, READ_ROW, MEAN, VAR_READ, VARIANCE, SQRT_INIT, SQRT_STEP,
                     DIV_READ, DIV_INIT, DIV_STEP, READ_GAMMA, READ_BETA, WRITE_OUTPUT, DONE_STATE);
    signal state : state_t := IDLE;

    type row_t is array (0 to COLS_G - 1) of data_t;
	signal row_buf : row_t;
    signal row_data : data_t;
    signal row_index : natural := 0;
    signal col_index : integer range 0 to COLS_G - 1 := 0;
    signal sum : signed(39 downto 0) := (others => '0');
    signal mean_val : data_t := (others => '0');
    signal var_sum : unsigned(59 downto 0) := (others => '0');

    signal radicand : unsigned(59 downto 0) := (others => '0');
    signal root : unsigned(29 downto 0) := (others => '0');
    signal root_rem : unsigned(31 downto 0) := (others => '0');
    signal sqrt_count : integer range 0 to 29 := 0;

    signal dividend, quotient : unsigned(42 downto 0) := (others => '0');
    signal div_rem : unsigned(30 downto 0) := (others => '0');
    signal div_count : integer range 0 to 42 := 0;
    signal negative : std_logic := '0';
    signal norm : signed(42 downto 0) := (others => '0');
    signal gamma_prod : signed(66 downto 0) := (others => '0');
    signal result : data_t := (others => '0');
begin

    mem <= ('1', '0', input_id, row_index, col_index, (others => '0')) when state = READ_ROW else
           ('1', '0', weight_id, 0, col_index, (others => '0')) when state = READ_GAMMA else
           ('1', '0', bias_id, 0, col_index, (others => '0')) when state = READ_BETA else
           ('1', '1', output_id, row_index, col_index, result) when state = WRITE_OUTPUT else
           MEM_IDLE;

    process(clk)
        variable diff : signed(24 downto 0);
        variable sq : signed(49 downto 0);
        variable sqrt_rem_next, trial : unsigned(31 downto 0);
        variable root_next : unsigned(29 downto 0);
        variable numerator : signed(42 downto 0);
        variable div_rem_next : unsigned(30 downto 0);
        variable quotient_next : unsigned(42 downto 0);
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state <= IDLE;
                done <= '0';
                row_index <= 0; col_index <= 0;
                sum <= (others => '0');
                var_sum <= (others => '0');
            else
                done <= '0';
                case state is
                    when IDLE =>
                        if start = '1' then
                            row_index <= first_row;
                            col_index <= 0;
                            sum <= (others => '0');
                            state <= READ_ROW;
                        end if;

                    when READ_ROW =>
                        if mem_ack = '1' then
                            row_buf(col_index) <= mem_rdata;
                            sum <= sum + resize(mem_rdata, sum'length);
                            if col_index = COLS_G - 1 then
                                col_index <= 0;
                                state <= MEAN;
                            else
                                col_index <= col_index + 1;
                            end if;
                        end if;

                    when MEAN =>
                        mean_val <= resize(sum / to_signed(COLS_G, sum'length), 24);
                        var_sum <= (others => '0');
                        state <= VAR_READ;

                    when VAR_READ =>
                        row_data <= row_buf(col_index);
                        state <= VARIANCE;

                    when VARIANCE =>
                        diff := resize(row_data, 25) - resize(mean_val, 25);
                        sq := diff * diff;
                        var_sum <= var_sum + resize(unsigned(sq), var_sum'length);
                        if col_index = COLS_G - 1 then
                            col_index <= 0;
                            state <= SQRT_INIT;
                        else
                            col_index <= col_index + 1;
                            state <= VAR_READ;
                        end if;

                    when SQRT_INIT =>
                        radicand <= var_sum / to_unsigned(COLS_G, 60) + EPSILON;
                        root <= (others => '0');
                        root_rem <= (others => '0');
                        sqrt_count <= 0;
                        state <= SQRT_STEP;

                    when SQRT_STEP =>
                        -- Koren se racuna po dva bita radikanda i jednom bitu rezultata po taktu.
                        sqrt_rem_next := shift_left(root_rem, 2);
                        sqrt_rem_next(1 downto 0) := radicand(59 downto 58);
                        trial := shift_left(resize(root, 32), 2) + 1;
                        root_next := shift_left(root, 1);
                        if sqrt_rem_next >= trial then
                            sqrt_rem_next := sqrt_rem_next - trial;
                            root_next(0) := '1';
                        end if;
                        root <= root_next;
                        root_rem <= sqrt_rem_next;
                        radicand <= shift_left(radicand, 2);
                        if sqrt_count = 29 then
                            state <= DIV_READ;
                        else
                            sqrt_count <= sqrt_count + 1;
                        end if;

                    when DIV_READ =>
                        row_data <= row_buf(col_index);
                        state <= DIV_INIT;

                    when DIV_INIT =>
                        diff := resize(row_data, 25) - resize(mean_val, 25);
                        numerator := shift_left(resize(diff, 43), FRAC_BITS);
                        negative <= numerator(42);
                        dividend <= unsigned(abs(numerator));
                        quotient <= (others => '0');
                        div_rem <= (others => '0');
                        div_count <= 0;
                        state <= DIV_STEP;

                    when DIV_STEP =>
                        div_rem_next := shift_left(div_rem, 1);
                        div_rem_next(0) := dividend(42);
                        quotient_next := shift_left(quotient, 1);
                        if div_rem_next >= resize(root, 31) then
                            div_rem_next := div_rem_next - resize(root, 31);
                            quotient_next(0) := '1';
                        end if;
                        div_rem <= div_rem_next;
                        dividend <= shift_left(dividend, 1);
                        quotient <= quotient_next;
                        if div_count = 42 then
                            if negative = '1' then
                                norm <= -signed(quotient_next);
                            else
                                norm <= signed(quotient_next);
                            end if;
                            state <= READ_GAMMA;
                        else
                            div_count <= div_count + 1;
                        end if;

                    when READ_GAMMA =>
                        if mem_ack = '1' then
                            gamma_prod <= norm * mem_rdata;
                            state <= READ_BETA;
                        end if;

                    when READ_BETA =>
                        if mem_ack = '1' then
                            result <= sat_data(shift_right(gamma_prod, FRAC_BITS) + resize(mem_rdata, gamma_prod'length));
                            state <= WRITE_OUTPUT;
                        end if;

                    when WRITE_OUTPUT =>
                        if mem_ack = '1' then
                            if col_index = COLS_G - 1 then
                                col_index <= 0;
                                if row_index = first_row + row_count - 1 then
                                    state <= DONE_STATE;
                                else
                                    row_index <= row_index + 1;
                                    sum <= (others => '0');
                                    state <= READ_ROW;
                                end if;
                            else
                                col_index <= col_index + 1;
                                state <= DIV_READ;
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
