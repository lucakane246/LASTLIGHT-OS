#ifndef LASTLIGHT_PLATFORM_H
#define LASTLIGHT_PLATFORM_H

// Override at build time with a header for a compatible RV32I board.
#ifdef LASTLIGHT_BOARD_HEADER
#include LASTLIGHT_BOARD_HEADER
#else
#include "board_gw2ar.h"
#endif

#endif
