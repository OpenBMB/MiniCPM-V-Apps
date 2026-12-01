// Stand-in for qnn_vit.cpp when the QAIRT headers are not on this machine.

#include "qnn_vit.h"

namespace qnnvit {

int init(const char *, const char *, int) {
    return -1;
}

bool runtime_available() {
    return false;
}

bool ready() {
    return false;
}

void shutdown() {}

int encode_rgba(const uint8_t *, int, int) {
    return -1;
}

const float * take_pending(int * n_tokens) {
    if (n_tokens) {
        *n_tokens = 0;
    }
    return nullptr;
}

}  // namespace qnnvit
