la   x10, msg
  la   x11, result
  addi x12, x0, 26

loop:
  lbu  x13, 0(x10)
  beq  x13, x0, end

  addi x14, x0, 97
  beq  x13, x14, vowel
  addi x14, x0, 101
  beq  x13, x14, vowel
  addi x14, x0, 105
  beq  x13, x14, vowel
  addi x14, x0, 111
  beq  x13, x14, vowel
  addi x14, x0, 117
  beq  x13, x14, vowel
  addi x14, x0, 121
  beq  x13, x14, vowel

  addi x12, x13, -96
  j    store

vowel:
  add  x13, x13, x12
  addi x14, x0, 122
  bge  x14, x13, store
  addi x13, x13, -26

store:
  sb   x13, 0(x11)
  addi x10, x10, 1
  addi x11, x11, 1
  j    loop

end:
  nop

msg:
  .asciiz "michaltrunghieuholesanguyen"

result:
  .zero 128