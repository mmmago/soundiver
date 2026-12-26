#include "SDSharedMemory.h"
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>

int SDOpenSharedMemory(const char *name) { return shm_open(name, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR); }
