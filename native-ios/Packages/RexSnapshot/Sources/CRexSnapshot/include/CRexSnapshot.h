#ifndef CREXSNAPSHOT_H
#define CREXSNAPSHOT_H
#include <stddef.h>
#include <stdint.h>

/* Declarations for native/rex_snapshot/RexSnapshot.h; the XCFramework ships no module map. */
int sp_rex_snapshot_vt(const uint8_t *input, size_t length, uint8_t **output, size_t *output_length, size_t *consumed);
void sp_rex_free(void *pointer);

#endif
