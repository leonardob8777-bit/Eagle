#ifndef TERMINUS_KASLR_LOG_H
#define TERMINUS_KASLR_LOG_H

int kslide_logf(int isError, const char *format, ...)
    __attribute__((format(printf, 2, 3)));
void kslide_log_perror(const char *label);

#endif
