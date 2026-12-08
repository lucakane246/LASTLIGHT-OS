ENTRY(_start)
MEMORY {
    rom (rx)  : ORIGIN = 0,          LENGTH = 48K
    ram (rw)  : ORIGIN = 0x00010000, LENGTH = 16K
}
SECTIONS {
    .text : { KEEP(*(.text.start)) *(.text .text.*) } > rom
    .data : { *(.rodata .rodata.* .srodata.*) *(.data .data.* .sdata .sdata.*) } > ram
    .bss (NOLOAD) : {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.* COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > ram
    __stack_top = ORIGIN(ram) + LENGTH(ram);
    ASSERT(__bss_end <= __stack_top - 1024, "Reserve at least 1 KiB for stack")
}
