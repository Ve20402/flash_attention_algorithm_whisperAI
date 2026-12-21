library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity tb_encoder_top is
    generic (ROWS_G : positive := 1);
end tb_encoder_top;

architecture Behavioral of tb_encoder_top is
    constant COLS_G : integer := 64;
    constant FF_COLS : integer := 4 * COLS_G;
    constant ONE : integer := 2**FRAC_BITS;

    type activation_mem_t is array (0 to ID_Y, 0 to ROWS_G - 1, 0 to FF_COLS - 1) of data_t;
    signal activations : activation_mem_t := (others => (others => (others => (others => '0'))));

    signal clk : std_logic := '0';
    signal rst, run, all_done : std_logic := '0';
    signal mem_req, mem_we, mem_ack : std_logic;
    signal mem_tensor : tensor_id_t;
    signal mem_row, mem_col : natural;
    signal mem_wdata, mem_rdata : data_t;
    signal cycle : natural := 0;
    signal output_count : natural := 0;
begin
    clk <= not clk after 5 ns;
    mem_ack <= mem_req when cycle mod 7 /= 0 else '0';

    dut : entity work.encoder_top
        generic map (ROWS_G => ROWS_G, HEADS => 1, TILE_ROWS => 2, KV_ROWS => 2)
        port map (clk => clk, rst => rst, run => run, all_done => all_done,
                  mem_req => mem_req, mem_we => mem_we, mem_tensor => mem_tensor,
                  mem_row => mem_row, mem_col => mem_col, mem_wdata => mem_wdata,
                  mem_ack => mem_ack, mem_rdata => mem_rdata);

    process(all)
    begin
        mem_rdata <= (others => '0');
        if mem_req = '1' and mem_we = '0' then
            case mem_tensor is
                when ID_X =>
                    if mem_col mod 2 = 0 then
                        mem_rdata <= to_signed(ONE, 24);
                    else
                        mem_rdata <= to_signed(-ONE, 24);
                    end if;
                when ID_LN1_W | ID_LN2_W =>
                    mem_rdata <= to_signed(ONE, 24);
                when ID_V_W | ID_FC2_W =>
                    if mem_row = mem_col then
                        mem_rdata <= to_signed(ONE, 24);
                    end if;
                when ID_FC1_B =>
                    if mem_col = 0 then
                        mem_rdata <= to_signed(ONE, 24);
                    elsif mem_col = 1 then
                        mem_rdata <= to_signed(-ONE, 24);
                    end if;
                when ID_LN1 to ID_Y =>
                    mem_rdata <= activations(mem_tensor, mem_row, mem_col);
                when others =>
                    null;
            end case;
        end if;
    end process;

    process(clk)
        variable expected : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                cycle <= 0;
                output_count <= 0;
            else
                cycle <= cycle + 1;
                if mem_req = '1' and mem_ack = '1' and mem_we = '1' then
                    assert mem_tensor >= ID_LN1 and mem_tensor <= ID_Y severity failure;
                    assert mem_row < ROWS_G and mem_col < FF_COLS severity failure;
                    activations(mem_tensor, mem_row, mem_col) <= mem_wdata;

                    if mem_col mod 2 = 0 then
                        expected := ONE;
                    else
                        expected := -ONE;
                    end if;

                    case mem_tensor is
                        when ID_LN1 | ID_LN2 | ID_V =>
                            assert abs(to_integer(mem_wdata) - expected) < 16
                                report "LayerNorm/V mismatch" severity failure;
                        when ID_ATTN =>
                            assert abs(to_integer(mem_wdata) - expected) < ONE / 20
                                report "FlashAttention mismatch" severity failure;
                        when ID_RES1 =>
                            assert mem_wdata = to_signed(expected, 24)
                                report "First residual mismatch" severity failure;
                        when ID_Y =>
                            if mem_col = 0 then
                                expected := ONE + 220553;
                            elsif mem_col = 1 then
                                expected := -ONE - 41591;
                            end if;
                            assert abs(to_integer(mem_wdata) - expected) < 128
                                report "Encoder output mismatch" severity failure;
                            output_count <= output_count + 1;
                        when others =>
                            null;
                    end case;
                end if;
            end if;
        end if;
    end process;

    process
    begin
        rst <= '1';
        wait until rising_edge(clk);
        wait until rising_edge(clk);
        rst <= '0';
        run <= '1';
        wait until rising_edge(clk);
        run <= '0';
        wait until all_done = '1' for 8 ms;
        assert all_done = '1' report "Encoder timeout" severity failure;
        assert output_count = ROWS_G * COLS_G report "Wrong output count" severity failure;
        report "ENCODER TEST PASSED, checked " & integer'image(output_count) & " output words" severity note;
        std.env.stop;
        wait;
    end process;
end Behavioral;
