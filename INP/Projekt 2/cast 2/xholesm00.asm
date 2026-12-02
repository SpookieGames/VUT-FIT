# Autor: Michal Holesa <xholesm00>
msg:
  .asciiz "michaltrunghieuholesanguyen"

result:
  .zero 128

# inicializacia
la a0, msg # ukazovatel do vstupu
la a1, result # ukazovatel do vystupu
lui a2, 0x44410
addi a2, a2, 0x440 # maska samohlasok
addi a3, x0, 26
addi a4, x0, 122 # hranica
addi a5, x0, 26 # dlzka abecedy
lbu t0, 0(a0) # prvy znak
beq t0, x0, end

loop:
  sll  t1, a2, t0
  srai t1, t1, 31 # -1 = samohlaska 0 = spoluhlaska
  addi t2, t0, -96 # kluc
  xor t3, t2, a3
  and t3, t3, t1
  xor a3, t2, t3 # samohlaska ? povodny kluc : novy kluc
  and t4, a3, t1 # posun
  add t5, t0, t4 # znak + posun
  slt t6, a4, t5 # 1 ak je vysledok > 'z'
  sub t6, x0, t6 # -1 alebo 0 (maska)
  and t6, t6, a5 # 26 alebo 0
  sub t5, t5, t6
  sb t5, 0(a1)
  addi a0, a0, 1 # dalsi znak vstupu
  addi a1, a1, 1 # dalsie miesto vo vystupe
  lbu t0, 0(a0)
  bne t0, x0, loop # pokracuj do konca retazca

end:
  sb x0, 0(a1)
