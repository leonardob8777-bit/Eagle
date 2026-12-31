#include "LaraKRW_prefix.h"
//
//  terminus_backend.h
//  lara
//
//  Terminus-derived ANE-direct runtime mode (GPL-3.0, see NOTICE_Terminus.txt).
//  Selected on 42-bit/MTE profiles when the socket carrier is unavailable.
//

#ifndef terminus_backend_h
#define terminus_backend_h

#include <stdint.h>
#include <stdbool.h>

int tb_runtime_supported(void);
int tb_select_mode(const char *reason);
int tb_bulk_begin(void);
int tb_bulk_read64(uint64_t addr, uint64_t *out);
int tb_bulk_end(void);
int tb_relay_read64(uint64_t addr, uint64_t *out);
int tb_kwrite64_zero(uint64_t addr);
int tb_kwrite64_max(uint64_t addr, uint64_t val);
int tb_kwrite64_exact(uint64_t addr, uint64_t val);
int tb_bulk_active(void);
uint64_t tb_bulk_ack_count(void);

#endif
