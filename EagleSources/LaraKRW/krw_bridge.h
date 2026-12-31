#include "LaraKRW_prefix.h"
//
//  krw_bridge.h
//  lara
//

#ifndef ds_h
#define ds_h

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

extern int control_socket;
extern int rw_socket;
extern uint64_t kernel_base;
extern uint64_t kernel_slide;

typedef void (*ds_log_callback_t)(const char *message);
typedef void (*ds_progress_callback_t)(double progress);
typedef void (*ds_status_callback_t)(const char *status);

void ds_set_log_callback(ds_log_callback_t callback);
void ds_set_progress_callback(ds_progress_callback_t callback);
void ds_set_status_callback(ds_status_callback_t callback);
int ds_run(void);
void ds_request_cancel(void);
void ds_fini(void);
int ds_hw_mte_enabled(void);
int ds_mte_carrier_only(void);
int ds_mte_degraded_mode(void);
void ds_suspend_carrier(void);
int ds_resume_carrier(void);
void lara_flush_cfprefsd(void);
void lara_flush_font_caches(void);
bool ds_is_ready(void);
bool ds_isvalid(uint64_t addr);
bool ds_is_mapped(uint64_t address);
bool ds_supports_kcall(void);
void ds_dump_state(void);
void ds_smartio_probe(void);
void ds_vfs_probe(void);
int ds_test_vfs_listdir(const char *path);
int ds_test_decrypt_self(void);
int ds_test_decrypt_synth(void);
int ds_krw_load_count(void);

uint64_t ds_kread64(uint64_t address);
bool ds_kread64_checked(uint64_t address, uint64_t *out);
uint32_t ds_kread32(uint64_t address);
uint16_t ds_kread16(uint64_t addr);
uint8_t ds_kread8(uint64_t addr);
void ds_kwrite64(uint64_t address, uint64_t value);
bool ds_kwrite64_checked(uint64_t address, uint64_t value);
bool ds_kwrite64_exact(uint64_t address, uint64_t value);
void ds_kwrite32_exact(uint64_t address, uint32_t value);
void ds_kwrite32(uint64_t address, uint32_t value);
void ds_kwrite16(uint64_t addr, uint16_t val);
void ds_kwrite8(uint64_t what, uint8_t val);
void ds_kread(uint64_t address, void *buffer, uint64_t size);
void ds_kwrite(uint64_t address, void *buffer, uint64_t size);
void ds_kwritezoneelement(uint64_t dst, const void *src, uint64_t len);
void ds_kreadbuf(uint64_t addr, void *buf, uint64_t len);
void ds_kwritebuf(uint64_t addr, const void *buf, uint64_t len);
void ds_khexdump(uint64_t addr, size_t size);
uint64_t ds_kreadptr(uint64_t va);
uint64_t ds_kreadsmrptr(uint64_t va);
uint64_t ds_kallocarrdec(uint64_t ptr);

uint64_t ds_get_kernel_base(void);
uint64_t ds_get_kernel_slide(void);

uint64_t ds_get_pcbinfo(void);
uint64_t ds_get_rw_socket_pcb(void);

uint64_t ds_get_our_proc(void);
uint64_t ds_get_our_task(void);

#define SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(v) \
    ([[[UIDevice currentDevice] systemVersion] compare:v options:NSNumericSearch] != NSOrderedAscending)

#endif /* ds_h */
