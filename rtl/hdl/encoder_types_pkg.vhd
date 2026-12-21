library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.all;
use work.fa_types_pkg.all;

package encoder_types_pkg is
    subtype tensor_id_t is integer range 0 to 26;

    constant ID_X : tensor_id_t := 0;
    constant ID_LN1 : tensor_id_t := 1;
    constant ID_Q : tensor_id_t := 2;
    constant ID_K : tensor_id_t := 3;
    constant ID_V : tensor_id_t := 4;
    constant ID_ATTN : tensor_id_t := 5;
    constant ID_PROJ : tensor_id_t := 6;
    constant ID_RES1 : tensor_id_t := 7;
    constant ID_LN2 : tensor_id_t := 8;
    constant ID_FF1 : tensor_id_t := 9;
    constant ID_FF2 : tensor_id_t := 10;
    constant ID_Y : tensor_id_t := 11;

    constant ID_LN1_W : tensor_id_t := 12;
    constant ID_LN1_B : tensor_id_t := 13;
    constant ID_Q_W : tensor_id_t := 14;
    constant ID_Q_B : tensor_id_t := 15;
    constant ID_K_W : tensor_id_t := 16;
    constant ID_V_W : tensor_id_t := 17;
    constant ID_V_B : tensor_id_t := 18;
    constant ID_OUT_W : tensor_id_t := 19;
    constant ID_OUT_B : tensor_id_t := 20;
    constant ID_LN2_W : tensor_id_t := 21;
    constant ID_LN2_B : tensor_id_t := 22;
    constant ID_FC1_W : tensor_id_t := 23;
    constant ID_FC1_B : tensor_id_t := 24;
    constant ID_FC2_W : tensor_id_t := 25;
    constant ID_FC2_B : tensor_id_t := 26;

    constant FRAC_BITS : integer := 18;
    constant LINEAR_TILE : integer := 64;
    constant LINEAR_OUT_TILE : integer := 8;

    type mem_req_t is record
        req : std_logic;
        we : std_logic;
        tensor : tensor_id_t;
        row : natural;
        col : natural;
        wdata : data_t;
    end record;

    constant MEM_IDLE : mem_req_t := ('0', '0', ID_X, 0, 0, (others => '0'));

    function sat_data(value : signed) return data_t;
end package;

package body encoder_types_pkg is
    function sat_data(value : signed) return data_t is
    begin
        if value > to_signed(2**23 - 1, value'length) then
            return to_signed(2**23 - 1, 24);
        elsif value < to_signed(-2**23, value'length) then
            return to_signed(-2**23, 24);
        else
            return resize(value, 24);
        end if;
    end function;
end package body;
