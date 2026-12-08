#ifndef LASTLIGHT_BOARD_GW2AR_H
#define LASTLIGHT_BOARD_GW2AR_H

#define BOARD_SD_INIT_DIV 40
#define BOARD_SD_RUN_DIV 4
#define BOARD_SCREEN_SETTLE 512
#define BOARD_BOOT_DRAIN 220000
#define MMIO(addr) (*(volatile uint32_t *)(addr))
#define UART_TX         MMIO(0x10000000)
#define UART_BUSY       MMIO(0x10000004)
#define UART_RX_READY   MMIO(0x10000008)
#define UART_RX         MMIO(0x1000000c)
#define KEY_READY       MMIO(0x10000010)
#define KEY_RX          MMIO(0x10000014)
#define UART_RX_DROPPED MMIO(0x10000018)
#define SOC_ID          MMIO(0x10000200)
#define SOC_BOARD       MMIO(0x10000204)
#define SOC_CLOCK       MMIO(0x10000208)
#define SOC_MEMORY      MMIO(0x1000020c)
#define SOC_VIDEO       MMIO(0x10000210)
#define SOC_STATUS      MMIO(0x10000214)
#define SOC_CYCLES      MMIO(0x10000218)
#define SD_TX           MMIO(0x10000100)
#define SD_STATUS       MMIO(0x10000104)
#define SD_RX           MMIO(0x10000108)
#define SD_DIV          MMIO(0x1000010c)
#define SD_CS           MMIO(0x10000110)

#endif
