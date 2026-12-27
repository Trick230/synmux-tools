/* getopt.c declares getenv itself, unlike Windows does. It only asks for POSIXLY_CORRECT. */
#define getenv(name) ((char *)0)
#include "share/getopt.c"
