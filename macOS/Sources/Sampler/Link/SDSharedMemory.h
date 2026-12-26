#ifndef SDSharedMemory_h
#define SDSharedMemory_h

/// Opens the shared memory of that name, or makes it: only for this user. -1 when it can't.
int SDOpenSharedMemory(const char *name);

#endif
