#include <assert.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int eagle_candidate_claim(uint64_t owner);
int eagle_candidate_install(int borrowed_fd, uint64_t owner, int reset_for_new_session);
int eagle_candidate_append(const void *bytes, size_t length, int synchronize);
int eagle_candidate_clear(void);
int eagle_candidate_sync(void);
int eagle_candidate_is_uncertain(void);
void eagle_candidate_fail_after_first_byte(void);

static void *writer(void *context) {
    long worker = (long)context;
    for (int index = 0; index < 80; ++index) {
        char line[32];
        int length = snprintf(line, sizeof(line), "T%ld-%d\n", worker, index);
        assert(length > 0 && length < (int)sizeof(line));
        assert(eagle_candidate_append(line, (size_t)length, 0) == 0);
    }
    return NULL;
}

int main(int argc, char **argv) {
    assert(argc == 2);
    int fd = open(argv[1], O_RDWR | O_APPEND | O_CREAT | O_EXCL, 0600);
    assert(fd >= 0);
    assert(eagle_candidate_claim(0xEA6E) == 0);
    assert(eagle_candidate_install(fd, 0xEA6E, 0) == 0);
    assert(eagle_candidate_install(fd, 0xEA6E, 0) == 0);
    assert(eagle_candidate_claim(0xBEEF) == -1);
    assert(eagle_candidate_install(fd, 0xBEEF, 0) == -1);
    pthread_t workers[8];
    for (long index = 0; index < 8; ++index) {
        assert(pthread_create(&workers[index], NULL, writer, (void *)index) == 0);
    }
    for (int index = 0; index < 20; ++index) {
        assert(eagle_candidate_clear() == 0);
    }
    for (int index = 0; index < 8; ++index) {
        assert(pthread_join(workers[index], NULL) == 0);
    }
    const char final[] = "FINAL\n";
    assert(eagle_candidate_append(final, sizeof(final) - 1, 1) == 0);
    assert(eagle_candidate_sync() == 0);
    assert(lseek(fd, 0, SEEK_SET) >= 0);
    char bytes[16384];
    ssize_t count = read(fd, bytes, sizeof(bytes) - 1);
    assert(count > 0 && count < (ssize_t)sizeof(bytes) - 1);
    bytes[count] = '\0';
    int records = 0;
    int final_records = 0;
    char *save = NULL;
    for (char *line = strtok_r(bytes, "\n", &save); line;
         line = strtok_r(NULL, "\n", &save)) {
        long worker = -1;
        int index = -1;
        if (strcmp(line, "FINAL") == 0) {
            final_records++;
            records++;
            continue;
        }
        assert(sscanf(line, "T%ld-%d", &worker, &index) == 2);
        assert(worker >= 0 && worker < 8 && index >= 0 && index < 80);
        records++;
    }
    assert(records > 0);
    assert(final_records == 1);

    int other = open("/dev/null", O_WRONLY | O_APPEND);
    assert(other >= 0);
    assert(eagle_candidate_install(other, 0xEA6E, 0) == -1);
    close(other);

    eagle_candidate_fail_after_first_byte();
    const char broken[] = "BROKEN\n";
    assert(eagle_candidate_append(broken, sizeof(broken) - 1, 0) == -1);
    assert(eagle_candidate_is_uncertain() == 1);
    struct stat before, after;
    assert(fstat(fd, &before) == 0);
    assert(eagle_candidate_append(final, sizeof(final) - 1, 0) == -1);
    assert(eagle_candidate_clear() == -1);
    assert(eagle_candidate_sync() == -1);
    assert(fstat(fd, &after) == 0 && after.st_size == before.st_size);
    close(fd);
    puts("PASS: one sink serializes concurrent writes/clear and quarantines partial writes");
    return 0;
}
