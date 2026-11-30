/* Memory layout of the Lab 2 standard programs (the shipped hex were linked with this file).
   The program starts at 0x60000000 (where tb_prog.v jumps). The page tables of the
   two address spaces only need one entry each, placed at fixed addresses:
     ASID A: root 0x60100000 (entry for VA 0x60000000 at +0x600), leaf 0x60101000
     ASID B: root 0x60108000 (entry at +0x600),                   leaf 0x60109000  */
ENTRY(_start)
SECTIONS
{
  .text      0x60000000 : { *(.text) }
  .pt_root_a 0x60100600 : { *(.pt_root_a) }
  .pt_leaf_a 0x60101000 : { *(.pt_leaf_a) }
  .pt_root_b 0x60108600 : { *(.pt_root_b) }
  .pt_leaf_b 0x60109000 : { *(.pt_leaf_b) }
  /DISCARD/ : { *(.data) *(.bss) *(.comment) }
}
