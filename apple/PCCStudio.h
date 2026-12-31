#ifndef PCC_STUDIO_H
#define PCC_STUDIO_H
#include <stdint.h>

/* Run on the main thread. Use receive and finish on a serial engine thread.
 * A request stays valid until finish. The engine supplies a complete v1
 * mount batch with byte counts in the caller-provided buffer. */
struct studio_request {
    const char *source;
    int64_t length;
    int64_t mode;     /* 0 script, 1 console input, 2 reset, 3 debug */
    int64_t capacity;
    int64_t used;
    int64_t status;   /* 0 ok, 1 script error, 2 stopped, 3 engine error */
    uint8_t batch[];
};

#ifdef __cplusplus
extern "C" {
#endif
int32_t studio_start(void *);
struct studio_request *studio_receive(void *);
void studio_finish(struct studio_request *);
int32_t studio_cancelled(void *);
int64_t studio_debug(int64_t line, int64_t utf8_address, int64_t byte_count);
#ifdef __cplusplus
}
#endif
#endif
