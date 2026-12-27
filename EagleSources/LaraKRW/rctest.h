#include "LaraKRW_prefix.h"
#ifndef rctest_h
#define rctest_h

#ifdef __cplusplus
extern "C" {
#endif

int lara_rcprobe(void);
int lara_rctest(const char *process);
int lara_rcdump2(void);
int lara_rcdump3(void);

#ifdef __cplusplus
}
#endif
#endif
