library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;
use work.encoder_types_pkg.all;

entity tb_encoder_stack_top is
    generic (LAYERS_G : positive := 2);
end tb_encoder_stack_top;

architecture Behavioral of tb_encoder_stack_top is
    constant COLS_G : integer := 64;
    constant FF_COLS : integer := 4 * COLS_G;
    constant ONE : integer := 2**FRAC_BITS;

    type activation_mem_t is array (0 to ID_Y, 0 to FF_COLS - 1) of data_t;
    signal activations : activation_mem_t := (others => (others => (others => '0')));

    signal clk : std_logic := '0';
    signal rst, run, all_done : std_logic := '0';
    signal mem_req, mem_we, mem_ack : std_logic;
    signal mem_tensor, output_tensor : tensor_id_t;
    signal mem_layer, mem_row, mem_col : natural;
    signal mem_wdata, mem_rdata : data_t;
    signal layer_count, output_count : natural := 0;
begin
    clk <= not clk after 5 ns;
    mem_ack <= mem_req;

    dut : entity work.encoder_stack_top
        generic map (LAYERS_G => LAYERS_G, ROWS_G => 1,
                     HEADS => 1, TILE_ROWS => 1, KV_ROWS => 1)
        port map (clk => clk, rst => rst, run => run, all_done => all_done,
                  output_tensor => output_tensor, mem_req => mem_req, mem_we => mem_we,
                  mem_layer => mem_layer, mem_tensor => mem_tensor,
                  mem_row => mem_row, mem_col => mem_col, mem_wdata => mem_wdata,
                  mem_ack => mem_ack, mem_rdata => mem_rdata);

    process(all)
    begin
        mem_rdata <= (others => '0');
        if mem_req = '1' and mem_we = '0' then
            if mem_tensor <= ID_Y then
                mem_rdata <= activations(mem_tensor, mem_col);
            elsif mem_tensor = ID_FC2_B and mem_col = 0 then
                mem_rdata <= to_signed((mem_layer + 1) * ONE, 24);
            end if;
        end if;
    end process;

    process(clk)
        variable expected : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                layer_count <= 0;
                output_count <= 0;
                activations <= (others => (others => (others => '0')));
                activations(ID_X, 0) <= to_signed(ONE, 24);
            elsif mem_req = '1' and mem_ack = '1' then
                if mem_tensor >= ID_LN1_W then
                    assert mem_layer = layer_count report "Wrong parameter layer" severity failure;
                else
                    assert mem_layer = 0 report "Wrong activation bank" severity failure;
                end if;

                if mem_we = '1' then
                    assert mem_tensor <= ID_Y and mem_row = 0 and mem_col < FF_COLS severity failure;
                    activations(mem_tensor, mem_col) <= mem_wdata;

                    if mem_tensor = ID_X or mem_tensor = ID_Y then
                        if layer_count mod 2 = 0 then
                            assert mem_tensor = ID_Y report "Wrong output buffer" severity failure;
                        else
                            assert mem_tensor = ID_X report "Wrong output buffer" severity failure;
                        end if;

                        expected := 0;
                        if mem_col = 0 then
                            expected := (1 + (layer_count + 1) * (layer_count + 2) / 2) * ONE;
                        end if;
                        assert mem_wdata = to_signed(expected, 24) report "Stack output mismatch" severity failure;

                        if output_count = COLS_G - 1 then
                            output_count <= 0;
                            layer_count <= layer_count + 1;
                        else
                            output_count <= output_count + 1;
                        end if;
                    end if;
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
        assert all_done = '1' report "Encoder stack timeout" severity failure;
        assert layer_count = LAYERS_G report "Wrong completed layer count" severity failure;
        if LAYERS_G mod 2 = 0 then
            assert output_tensor = ID_X severity failure;
        else
            assert output_tensor = ID_Y severity failure;
        end if;
        report "ENCODER STACK TEST PASSED, checked " & integer'image(layer_count) & " layers" severity note;
        std.env.stop;
        wait;
    end process;
end Behavioral;
