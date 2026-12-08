// Goose compiler — its version, a translation unit of its own: the header
// the build writes (cmake/version.cmake) changes with every commit, and
// only this file is compiled again for it.
#include "goose_version.h"

namespace goose {

const char *SunbitVersion() { return SUNBIT_VERSION; }
const char *GooseBaseline() { return "052dc6ff8d749decc0346ee1bb73dc2772385115"; }

const char *CompilerVersion() { return GOOSE_VERSION; }

}  // namespace goose
