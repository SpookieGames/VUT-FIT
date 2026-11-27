-- cpu.vhd: Simple 8-bit CPU (BrainFuck interpreter)
-- Copyright (C) 2026 Brno University of Technology,
--                    Faculty of Information Technology
-- Author(s): Michal Holesa <xholesm00 AT stud.fit.vutbr.cz>
--
-- Princip cinnosti:
--   program a data su v jednej pamati RAM (program@data)
--   PC je ukazatel na aktualnu instrukciu
--   PTR je ukazatel na aktualnu datovu bunku
--   CNT je pocitadlo zatvoriek pri preskakovani tela cyklu
--   RAS je zasobnik navratovych adries pre cykly (16 urovni)
--   FSM je Moore automat
--
-- Instrukcie:
--   > <  -- PTR + 1 / PTR - 1
--   + -  -- mem[PTR] + 1 / mem[PTR] - 1
--   [ ]  -- while cyklus
--   ( )  -- do-while cyklus
--   .    -- vypis mem[PTR]
--   ,    -- nacitanie znaku do mem[PTR]
--   @    -- halt, ostatne znaky sa ignoruju
--
-- Pamat je synchronna preto kazda instrukcia ma aspon dva stavy (citanie + vykonanie)
--
library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

-- ----------------------------------------------------------------------------
--                        Entity declaration
-- ----------------------------------------------------------------------------
entity cpu is
 port (
   CLK   : in std_logic;  -- hodinovy signal
   RESET : in std_logic;  -- asynchronni reset procesoru
   EN    : in std_logic;  -- povoleni cinnosti procesoru

   -- synchronni pamet RAM
   DATA_ADDR  : out std_logic_vector(12 downto 0); -- adresa do pameti
   DATA_WDATA : out std_logic_vector(7 downto 0); -- mem[DATA_ADDR] <- DATA_WDATA pokud DATA_EN='1'
   DATA_RDATA : in std_logic_vector(7 downto 0);  -- DATA_RDATA <- ram[DATA_ADDR] pokud DATA_EN='1'
   DATA_RDWR  : out std_logic;                    -- cteni (1) / zapis (0)
   DATA_EN    : out std_logic;                    -- povoleni cinnosti

   -- vstupni port
   IN_DATA   : in std_logic_vector(7 downto 0);   -- IN_DATA <- stav klavesnice pokud IN_VLD='1' a IN_REQ='1'
   IN_VLD    : in std_logic;                      -- data platna
   IN_REQ    : out std_logic;                     -- pozadavek na vstup data

   -- vystupni port
   OUT_DATA : out  std_logic_vector(7 downto 0);  -- zapisovana data
   OUT_BUSY : in std_logic;                       -- LCD je zaneprazdnen (1), nelze zapisovat
   OUT_INV  : out std_logic;                      -- pozadavek na aktivaci inverzniho zobrazeni (1)
   OUT_WE   : out std_logic;                      -- LCD <- OUT_DATA pokud OUT_WE='1' a OUT_BUSY='0'

   -- stavove signaly
   READY    : out std_logic;                      -- hodnota 1 znamena, ze byl procesor inicializovan
   DONE     : out std_logic                       -- hodnota 1 znamena, ze procesor ukoncil vykonavani programu (narazil na instrukci halt)
 );
end cpu;


-- ----------------------------------------------------------------------------
--                      Architecture declaration
-- ----------------------------------------------------------------------------
architecture behavioral of cpu is
  -- PC
  signal pc_reg : std_logic_vector(12 downto 0);
  signal pc_inc : std_logic;
  signal pc_ld  : std_logic;

  -- PTR
  signal ptr_reg : std_logic_vector(12 downto 0);
  signal ptr_inc : std_logic;
  signal ptr_dec : std_logic;

  -- CNT
  signal cnt_reg  : std_logic_vector(12 downto 0);
  signal cnt_one  : std_logic;
  signal cnt_inc  : std_logic;
  signal cnt_dec  : std_logic;
  signal cnt_last : std_logic;

  -- RAS 
  -- ras_reg(0) je vrchol
  type t_ras is array (0 to 15) of std_logic_vector(12 downto 0);
  signal ras_reg  : t_ras;
  signal ras_push : std_logic;                 
  signal ras_pop  : std_logic;

  signal sel_addr : std_logic; -- MX1
  signal sel_wdata : std_logic_vector(1 downto 0); -- MX2

  signal data_zero : std_logic;

  -- Dekoder instrukci
  type t_ins is (
    I_PTR_INC, I_PTR_DEC,
    I_DATA_INC, I_DATA_DEC,
    I_WHILE_BEG, I_WHILE_END,
    I_DO_BEG, I_DO_END,
    I_PRINT, I_READ,
    I_HALT,
    I_NOP
  );
  signal dec_ins : t_ins;

  -- Konecny automat
  type t_state is (
    S_INIT_RD, S_INIT_CHK,   -- hledani '@'
    S_FETCH, S_DECODE,       -- nacteni a dekodovani instrukce
    S_INC_RD, S_INC_WR,      -- +
    S_DEC_RD, S_DEC_WR,      -- -
    S_PRINT_RD, S_PRINT_WAIT,-- .
    S_READ_WAIT,             -- ,
    S_WHILE_RD, S_WHILE_CHK, -- [
    S_SKIP_RD, S_SKIP_CHK,   -- skip tela cyklu [ ... ]
    S_DO_PUSH,               -- (
    S_END_RD, S_END_CHK,     -- ] a )
    S_HALT                   -- @
  );
  signal pstate : t_state;
  signal nstate : t_state;

begin
  -- Dataflow cast
  OUT_INV <= '0'; -- podla zadania
  READY <= '0' when (pstate = S_INIT_RD) or (pstate = S_INIT_CHK) else '1'; -- dokoncenie hladania @
  DONE  <= '1' when (pstate = S_HALT) else '0'; -- automat zostal v S_HALT

  DATA_ADDR <= pc_reg when (sel_addr = '1') else ptr_reg; -- MX1

  -- MX2
  with sel_wdata select
    DATA_WDATA <= IN_DATA        when "00",
                  DATA_RDATA - 1 when "01",
                  DATA_RDATA + 1 when others;

  OUT_DATA <= DATA_RDATA;

  -- komparatory
  data_zero <= '1' when (conv_integer(DATA_RDATA) = 0) else '0';
  cnt_last  <= '1' when (conv_integer(cnt_reg) = 1) else '0';

  -- PC
  pc_proc : process (CLK, RESET)
  begin
    if (RESET = '1') then
      pc_reg <= (others => '0');
    elsif (CLK'event) and (CLK = '1') then
      if (EN = '1') then
        if (pc_ld = '1') then
          pc_reg <= ras_reg(0);
        elsif (pc_inc = '1') then
          pc_reg <= pc_reg + 1;
        end if;
      end if;
    end if;
  end process;

  -- PTR
  ptr_proc : process (CLK, RESET)
  begin
    if (RESET = '1') then
      ptr_reg <= (others => '0');
    elsif (CLK'event) and (CLK = '1') then
      if (EN = '1') then
        if (ptr_inc = '1') then
          ptr_reg <= ptr_reg + 1;
        elsif (ptr_dec = '1') then
          ptr_reg <= ptr_reg - 1;
        end if;
      end if;
    end if;
  end process;

  -- CNT: hlbka vnorenia pri preskakovani
  cnt_proc : process (CLK, RESET)
  begin
    if (RESET = '1') then
      cnt_reg <= (others => '0');
    elsif (CLK'event) and (CLK = '1') then
      if (EN = '1') then
        if (cnt_one = '1') then
          cnt_reg <= "0000000000001";
        elsif (cnt_inc = '1') then
          cnt_reg <= cnt_reg + 1;
        elsif (cnt_dec = '1') then
          cnt_reg <= cnt_reg - 1;
        end if;
      end if;
    end if;
  end process;

  -- RAS (posuvny registr, vrchol zasobniku je ras_reg(0))
  -- push: posunie vsetko o jedno nizsie, vrch PC
  -- pop: posunie vsetko o jedno vyssie, dno nuly
  ras_proc : process (CLK, RESET)
  begin
    if (RESET = '1') then
      ras_reg <= (others => (others => '0'));
    elsif (CLK'event) and (CLK = '1') then
      if (EN = '1') then
        if (ras_push = '1') then
          ras_reg(0) <= pc_reg;
          for i in 1 to 15 loop
            ras_reg(i) <= ras_reg(i - 1);
          end loop;
        elsif (ras_pop = '1') then
          for i in 0 to 14 loop
            ras_reg(i) <= ras_reg(i + 1);
          end loop;
          ras_reg(15) <= (others => '0');
        end if;
      end if;
    end if;
  end process;

  
  -- Dekoder instrukci
  dec_proc : process (DATA_RDATA)
  begin
    case DATA_RDATA is
      when X"3E"  => dec_ins <= I_PTR_INC;     -- >
      when X"3C"  => dec_ins <= I_PTR_DEC;     -- <
      when X"2B"  => dec_ins <= I_DATA_INC;    -- +
      when X"2D"  => dec_ins <= I_DATA_DEC;    -- -
      when X"5B"  => dec_ins <= I_WHILE_BEG;   -- [
      when X"5D"  => dec_ins <= I_WHILE_END;   -- ]
      when X"28"  => dec_ins <= I_DO_BEG;      -- (
      when X"29"  => dec_ins <= I_DO_END;      -- )
      when X"2E"  => dec_ins <= I_PRINT;       -- .
      when X"2C"  => dec_ins <= I_READ;        -- ,
      when X"40"  => dec_ins <= I_HALT;        -- @
      when others => dec_ins <= I_NOP;         -- ostatne znaky sa ignoruju
    end case;
  end process;

  -- FSM registr aktualniho stavu
  pstate_proc : process (CLK, RESET)
  begin
    if (RESET = '1') then
      pstate <= S_INIT_RD;
    elsif (CLK'event) and (CLK = '1') then
      if (EN = '1') then
        pstate <= nstate;
      end if;
    end if;
  end process;

  -- FSM
  fsm_proc : process (pstate, dec_ins, data_zero, cnt_last, IN_VLD, OUT_BUSY, EN)
  begin
    -- default hodnoty
    nstate    <= pstate;
    pc_inc    <= '0';
    pc_ld     <= '0';
    ptr_inc   <= '0';
    ptr_dec   <= '0';
    cnt_one   <= '0';
    cnt_inc   <= '0';
    cnt_dec   <= '0';
    ras_push  <= '0';
    ras_pop   <= '0';
    sel_addr  <= '0';
    sel_wdata <= "00";
    DATA_EN   <= '0';
    DATA_RDWR <= '1';
    IN_REQ    <= '0';
    OUT_WE    <= '0';

    case pstate is
      -- S_INIT_RD: precita bunku na adrese PTR
      when S_INIT_RD =>
        sel_addr <= '0';
        DATA_EN  <= '1';
        nstate   <= S_INIT_CHK;

      -- S_INIT_CHK: PTR sa zvysi vzdy
      when S_INIT_CHK =>
        ptr_inc <= '1';
        if (dec_ins = I_HALT) then
          nstate <= S_FETCH;
        else
          nstate <= S_INIT_RD;
        end if;

      -- S_FETCH: precita instrukciu z PC
      when S_FETCH =>
        sel_addr <= '1';
        DATA_EN  <= '1';
        nstate   <= S_DECODE;

      -- S_DECODE: dec_ins je uz platny
      when S_DECODE =>
        case dec_ins is
          when I_PTR_INC =>
            ptr_inc <= '1';
            pc_inc  <= '1';
            nstate  <= S_FETCH;
          when I_PTR_DEC =>
            ptr_dec <= '1';
            pc_inc  <= '1';
            nstate  <= S_FETCH;
          when I_DATA_INC =>
            nstate <= S_INC_RD;
          when I_DATA_DEC =>
            nstate <= S_DEC_RD;
          when I_WHILE_BEG =>
            pc_inc <= '1';
            nstate <= S_WHILE_RD;
          when I_WHILE_END =>
            nstate <= S_END_RD;
          when I_DO_BEG =>
            pc_inc <= '1';
            nstate <= S_DO_PUSH;
          when I_DO_END =>
            nstate <= S_END_RD;
          when I_PRINT =>
            nstate <= S_PRINT_RD;
          when I_READ =>
            nstate <= S_READ_WAIT;
          when I_HALT =>
            nstate <= S_HALT;
          when I_NOP =>
            pc_inc <= '1';
            nstate <= S_FETCH;
        end case;

      -- +
      -- S_INC_RD: precita mem[PTR]
      when S_INC_RD =>
        sel_addr <= '0';
        DATA_EN  <= '1';
        nstate   <= S_INC_WR;

      -- S_INC_WR: zapise RDATA + 1 spat na tu istu adresu
      when S_INC_WR =>
        sel_addr  <= '0';
        sel_wdata <= "10";
        DATA_EN   <= '1';
        DATA_RDWR <= '0';
        pc_inc    <= '1';
        nstate    <= S_FETCH;

      -- -
      -- S_DEC_RD: precita mem[PTR]
      when S_DEC_RD =>
        sel_addr <= '0';
        DATA_EN  <= '1';
        nstate   <= S_DEC_WR;

      -- S_DEC_WR: zapise RDATA - 1 spat na tu istu adresu
      when S_DEC_WR =>
        sel_addr  <= '0';
        sel_wdata <= "01";
        DATA_EN   <= '1';
        DATA_RDWR <= '0';
        pc_inc    <= '1';
        nstate    <= S_FETCH;

      -- .
      -- S_PRINT_RD: precita mem[PTR]
      when S_PRINT_RD =>
        sel_addr <= '0';
        DATA_EN  <= '1';
        nstate   <= S_PRINT_WAIT;

      -- S_PRINT_WAIT: caka kym LCD nie je busy
      when S_PRINT_WAIT =>
        if (OUT_BUSY = '0') then
          OUT_WE <= '1';
          pc_inc <= '1';
          nstate <= S_FETCH;
        end if;

      -- ,
      -- S_READ_WAIT: drzi IN_REQ kym nepride platny znak a nasledne ho zapise do mem[PTR]
      when S_READ_WAIT =>
        IN_REQ <= '1';
        if (IN_VLD = '1') then
          sel_addr  <= '0';
          sel_wdata <= "00";
          DATA_EN   <= '1';
          DATA_RDWR <= '0';
          pc_inc    <= '1';
          nstate    <= S_FETCH;
        end if;

      -- [
      -- S_WHILE_RD: precita mem[PTR] na testovanie podmienky
      when S_WHILE_RD =>
        sel_addr <= '0';
        DATA_EN  <= '1';
        nstate   <= S_WHILE_CHK;

      -- S_WHILE_CHK: 0 preskoci telo cyklu, inak ulozi PC
      when S_WHILE_CHK =>
        if (data_zero = '1') then
          cnt_one <= '1';
          nstate  <= S_SKIP_RD;
        else
          ras_push <= '1';
          nstate   <= S_FETCH;
        end if;

      -- S_SKIP_RD: precita znak na adrese PC
      when S_SKIP_RD =>
        sel_addr <= '1';
        DATA_EN  <= '1';
        nstate   <= S_SKIP_CHK;

      -- S_SKIP_CHK 
      -- [ zvysi CNT
      -- ] ho znizi
      -- koniec ked CNT = 1 pri ]
      when S_SKIP_CHK =>
        pc_inc <= '1';
        nstate <= S_SKIP_RD;
        if (dec_ins = I_WHILE_BEG) then
          cnt_inc <= '1';
        elsif (dec_ins = I_WHILE_END) then
          cnt_dec <= '1';
          if (cnt_last = '1') then
            nstate <= S_FETCH;
          end if;
        end if;

      -- (
      -- S_DO_PUSH: ulozi sa len navratova adresa
      when S_DO_PUSH =>
        ras_push <= '1';
        nstate   <= S_FETCH;

      -- ] )
      -- S_END_RD: precita mem[PTR]
      when S_END_RD =>
        sel_addr <= '0';
        DATA_EN  <= '1';
        nstate   <= S_END_CHK;

      -- S_END_CHK: 0 koniec cyklu
      -- inak skok spat na zaciatok tela
      when S_END_CHK =>
        if (data_zero = '1') then
          ras_pop <= '1';
          pc_inc  <= '1';
        else
          pc_ld <= '1';
        end if;
        nstate <= S_FETCH;

      -- @
      -- S_HALT: koncovy stav
      -- DONE = 1
      when S_HALT =>
        nstate <= S_HALT;

    end case;

    -- EN = 0
    if (EN = '0') then
      DATA_EN <= '0';
      IN_REQ  <= '0';
      OUT_WE  <= '0';
    end if;
  end process;

end behavioral;
